import AVFoundation
import AudioToolbox
import CoreAudio
import CoreMedia
import Foundation
import ScreenCaptureKit

public enum IncomingAudioCaptureError: LocalizedError {
    case processTapCreationFailed(OSStatus)
    case tapFormatUnavailable(OSStatus)
    case aggregateDeviceFailed(OSStatus)
    case ioProcCreationFailed(OSStatus)
    case deviceStartFailed(OSStatus)
    case noDisplayForScreenCapture
    case screenCaptureFailed(String)
    case inputDeviceBindingFailed(String, OSStatus)
    case inputDeviceFormatInvalid(String)
    case inputEngineStartFailed(String, String)

    public var errorDescription: String? {
        switch self {
        case .processTapCreationFailed(let status):
            return "시스템 오디오 탭 생성 실패 (OSStatus: \(status)). 시스템 설정에서 오디오 녹음 권한을 확인해 주세요."
        case .tapFormatUnavailable(let status):
            return "오디오 탭 포맷을 읽지 못했습니다 (OSStatus: \(status))."
        case .aggregateDeviceFailed(let status):
            return "가상 캡처 장치 생성 실패 (OSStatus: \(status))."
        case .ioProcCreationFailed(let status):
            return "오디오 캡처 콜백 등록 실패 (OSStatus: \(status))."
        case .deviceStartFailed(let status):
            return "시스템 오디오 캡처 시작 실패 (OSStatus: \(status))."
        case .noDisplayForScreenCapture:
            return "시스템 오디오 캡처를 위한 디스플레이 정보를 찾을 수 없습니다."
        case .screenCaptureFailed(let detail):
            return "시스템 오디오 캡처 실패: \(detail)"
        case .inputDeviceBindingFailed(let name, let status):
            return "입력 장치 '\(name)' 연결 실패 (OSStatus: \(status))."
        case .inputDeviceFormatInvalid(let name):
            return "입력 장치 '\(name)'에서 유효한 오디오 포맷을 찾을 수 없습니다."
        case .inputEngineStartFailed(let name, let detail):
            return "입력 장치 '\(name)' 캡처 시작 실패: \(detail)"
        }
    }
}

/// Captures incoming call audio (system audio excluding CallSpeak's own TTS, or a chosen input device)
/// and emits PCM buffers + live RMS audio levels for real-time speech recognition.
public final class IncomingAudioCapturer: NSObject, @unchecked Sendable {
    public var onAudioBuffer: ((AVAudioPCMBuffer, Float) -> Void)?
    public var onCaptureStoppedWithError: ((String) -> Void)?

    private let captureQueue = DispatchQueue(label: "io.github.samheuk7.callspeak.incoming.audio", qos: .userInteractive)
    private let stateLock = NSLock()
    private var isRunning = false

    // Core Audio Process Tap (macOS 14.2+)
    private var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var tapFormat: AVAudioFormat?

    // ScreenCaptureKit fallback (macOS 13.0–14.1 or fallback)
    private var scStream: SCStream?

    // Input device mode (AVAudioEngine)
    private var inputEngine: AVAudioEngine?

    public override init() {
        super.init()
    }

    deinit {
        stop()
    }

    // MARK: - Public Capture Controls

    /// Starts a brief system audio capture probe to trigger the macOS System Audio Recording
    /// permission prompt and verify the tap can initialize cleanly, then stops immediately.
    public static func probeSystemAudioCapturePermission() async throws {
        let probe = IncomingAudioCapturer()
        try await probe.startSystemAudioCapture()
        try? await Task.sleep(nanoseconds: 250_000_000)
        probe.stop()
    }

    public func startSystemAudioCapture() async throws {
        stop()

        if #available(macOS 14.2, *) {
            do {
                try startCoreAudioProcessTap()
                return
            } catch {
                // Clean up any partial Core Audio resources before trying ScreenCaptureKit fallback.
                stopCoreAudioTapResources()
                try await startScreenCaptureKitAudio()
                return
            }
        } else {
            try await startScreenCaptureKitAudio()
        }
    }

    public func startInputDeviceCapture(deviceID: AudioDeviceID, deviceName: String) throws {
        stop()

        let engine = AVAudioEngine()
        guard let inputUnit = engine.inputNode.audioUnit else {
            throw IncomingAudioCaptureError.inputDeviceBindingFailed(deviceName, -1)
        }

        var targetID = deviceID
        let status = AudioUnitSetProperty(
            inputUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &targetID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else {
            throw IncomingAudioCaptureError.inputDeviceBindingFailed(deviceName, status)
        }

        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0 && hwFormat.channelCount > 0 else {
            throw IncomingAudioCaptureError.inputDeviceFormatInvalid(deviceName)
        }

        inputNode.removeTap(onBus: 0)
        // Small 512-frame tap (~10.6ms at 48kHz) keeps speech recognition streaming ultra-responsive.
        inputNode.installTap(onBus: 0, bufferSize: 512, format: hwFormat) { [weak self] buffer, _ in
            guard let self, buffer.frameLength > 0 else { return }
            let level = Self.computeRMSLevel(buffer)
            self.onAudioBuffer?(buffer, level)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw IncomingAudioCaptureError.inputEngineStartFailed(deviceName, error.localizedDescription)
        }

        stateLock.lock()
        inputEngine = engine
        isRunning = true
        stateLock.unlock()
    }

    public func stop() {
        stateLock.lock()
        let engine = inputEngine
        inputEngine = nil
        let stream = scStream
        scStream = nil
        isRunning = false
        stateLock.unlock()

        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }

        if let stream {
            stream.stopCapture { _ in }
        }

        stopCoreAudioTapResources()
    }

    // MARK: - Core Audio Process Tap (macOS 14.2+)

    @available(macOS 14.2, *)
    private func startCoreAudioProcessTap() throws {
        var excludedProcesses: [AudioObjectID] = []
        if let selfProcessObject = Self.currentProcessAudioObjectID() {
            excludedProcesses.append(selfProcessObject)
        }

        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedProcesses)
        let tapUUID = UUID()
        description.uuid = tapUUID
        description.name = "CallSpeak Incoming Call Tap"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var createdTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &createdTapID)
        guard tapStatus == noErr, createdTapID != AudioObjectID(kAudioObjectUnknown) else {
            throw IncomingAudioCaptureError.processTapCreationFailed(tapStatus)
        }
        self.tapID = createdTapID

        // Query tap stream format
        var asbd = AudioStreamBasicDescription()
        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let fmtStatus = AudioObjectGetPropertyData(createdTapID, &formatAddress, 0, nil, &formatSize, &asbd)
        guard fmtStatus == noErr, let format = AVAudioFormat(streamDescription: &asbd) else {
            throw IncomingAudioCaptureError.tapFormatUnavailable(fmtStatus)
        }
        self.tapFormat = format

        // Wrap tap in a private Aggregate Device (tap-only so physical mics are never accidentally mixed in)
        let aggregateUID = "io.github.samheuk7.callspeak.tap.agg.\(UUID().uuidString)"
        let tapEntry: [String: Any] = [
            kAudioSubTapUIDKey: tapUUID.uuidString,
            kAudioSubTapDriftCompensationKey: true
        ]
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "CallSpeak Tap Aggregate",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [tapEntry]
        ]

        var createdAggregateID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &createdAggregateID)
        guard aggStatus == noErr, createdAggregateID != AudioObjectID(kAudioObjectUnknown) else {
            throw IncomingAudioCaptureError.aggregateDeviceFailed(aggStatus)
        }
        self.aggregateDeviceID = createdAggregateID

        // Register realtime IOProc block on the private aggregate device
        var createdIOProcID: AudioDeviceIOProcID?
        let capturedFormat = format
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(&createdIOProcID, createdAggregateID, captureQueue) {
            [weak self] _, inInputData, _, _, _ in
            guard let self else { return }
            guard let pcm = Self.pcmBuffer(from: inInputData, format: capturedFormat),
                  pcm.frameLength > 0 else {
                return
            }
            let level = Self.computeRMSLevel(pcm)
            self.onAudioBuffer?(pcm, level)
        }
        guard ioStatus == noErr, let procID = createdIOProcID else {
            throw IncomingAudioCaptureError.ioProcCreationFailed(ioStatus)
        }
        self.ioProcID = procID

        let startStatus = AudioDeviceStart(createdAggregateID, procID)
        guard startStatus == noErr else {
            throw IncomingAudioCaptureError.deviceStartFailed(startStatus)
        }

        stateLock.lock()
        isRunning = true
        stateLock.unlock()
    }

    private func stopCoreAudioTapResources() {
        if let procID = ioProcID, aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioDeviceStop(aggregateDeviceID, procID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, procID)
        }
        ioProcID = nil

        if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }

        if tapID != AudioObjectID(kAudioObjectUnknown) {
            if #available(macOS 14.2, *) {
                AudioHardwareDestroyProcessTap(tapID)
            }
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        tapFormat = nil
    }

    private static func currentProcessAudioObjectID() -> AudioObjectID? {
        var pid = getpid()
        var processObjectID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &pid,
            &size,
            &processObjectID
        )
        guard status == noErr, processObjectID != AudioObjectID(kAudioObjectUnknown) else {
            return nil
        }
        return processObjectID
    }

    // MARK: - ScreenCaptureKit Fallback (macOS 13.0+)

    private func startScreenCaptureKitAudio() async throws {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw IncomingAudioCaptureError.screenCaptureFailed(error.localizedDescription)
        }

        guard let display = content.displays.first else {
            throw IncomingAudioCaptureError.noDisplayForScreenCapture
        }

        let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        // Minimal video footprint since we only need audio
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 2)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: captureQueue)
            try await stream.startCapture()
        } catch {
            throw IncomingAudioCaptureError.screenCaptureFailed(error.localizedDescription)
        }

        stateLock.withLock {
            scStream = stream
            isRunning = true
        }
    }

    // MARK: - PCM Helpers

    public static func pcmBuffer(from inputData: UnsafePointer<AudioBufferList>, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        guard let firstBuf = abl.first, firstBuf.mDataByteSize > 0 else { return nil }

        let bytesPerFrame = max(1, Int(format.streamDescription.pointee.mBytesPerFrame))
        let frameCount = AVAudioFrameCount(Int(firstBuf.mDataByteSize) / bytesPerFrame)
        guard frameCount > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return nil
        }
        pcm.frameLength = frameCount

        let dstABL = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
        let copyCount = min(abl.count, dstABL.count)
        for idx in 0..<copyCount {
            guard let srcPtr = abl[idx].mData, let dstPtr = dstABL[idx].mData else { continue }
            let byteCount = min(Int(abl[idx].mDataByteSize), Int(dstABL[idx].mDataByteSize))
            if byteCount > 0 {
                memcpy(dstPtr, srcPtr, byteCount)
            }
        }
        return pcm
    }

    public static func pcmBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferDataIsReady(sampleBuffer),
              let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }
        var asbd = asbdPtr.pointee
        guard let format = AVAudioFormat(streamDescription: &asbd) else { return nil }

        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return nil
        }
        pcm.frameLength = frameCount

        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: pcm.mutableAudioBufferList
        )
        guard status == noErr else { return nil }
        return pcm
    }

    /// Computes normalized RMS level in 0...1 for Float32 (interleaved or non-interleaved) or Int16 PCM buffers.
    public static func computeRMSLevel(_ buffer: AVAudioPCMBuffer) -> Float {
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }

        if buffer.format.commonFormat == .pcmFormatFloat32 {
            if !buffer.format.isInterleaved, let channels = buffer.floatChannelData {
                let chCount = max(1, Int(buffer.format.channelCount))
                var sumSq: Float = 0
                for ch in 0..<chCount {
                    let ptr = channels[ch]
                    for i in 0..<frames {
                        let s = ptr[i]
                        sumSq += s * s
                    }
                }
                let rms = sqrt(sumSq / Float(frames * chCount))
                return min(1.0, rms * 4.0)
            } else {
                let abl = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
                guard let first = abl.first, let raw = first.mData else { return 0 }
                let sampleCount = Int(first.mDataByteSize) / MemoryLayout<Float>.size
                guard sampleCount > 0 else { return 0 }
                let ptr = raw.assumingMemoryBound(to: Float.self)
                var sumSq: Float = 0
                for i in 0..<sampleCount {
                    let s = ptr[i]
                    sumSq += s * s
                }
                let rms = sqrt(sumSq / Float(sampleCount))
                return min(1.0, rms * 4.0)
            }
        }

        if buffer.format.commonFormat == .pcmFormatInt16, let channels = buffer.int16ChannelData {
            let ptr = channels[0]
            var sumSq: Float = 0
            for i in 0..<frames {
                let s = Float(ptr[i]) / Float(Int16.max)
                sumSq += s * s
            }
            let rms = sqrt(sumSq / Float(frames))
            return min(1.0, rms * 4.0)
        }

        return 0
    }

    /// Zero-latency fast path for SFSpeechAudioBufferRecognitionRequest:
    /// avoids per-chunk sample-rate FIR resampling delay by keeping native sample rate
    /// and passing non-interleaved Float32 straight through (or fast direct mono mixdown for interleaved buffers).
    public static func prepareFastSpeechBuffer(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard input.frameLength > 0 else { return nil }

        // Already non-interleaved Float32 (standard AVAudioEngine / ScreenCaptureKit format) -> zero copy!
        if input.format.commonFormat == .pcmFormatFloat32 && !input.format.isInterleaved {
            return input
        }

        // Interleaved Float32 (common for Core Audio Process Tap) -> direct lock-free mono mixdown at native rate
        if input.format.commonFormat == .pcmFormatFloat32 && input.format.isInterleaved {
            let frames = Int(input.frameLength)
            let channels = max(1, Int(input.format.channelCount))
            guard let monoFmt = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: input.format.sampleRate,
                channels: 1,
                interleaved: false
            ),
            let out = AVAudioPCMBuffer(pcmFormat: monoFmt, frameCapacity: input.frameLength),
            let dst = out.floatChannelData?[0] else {
                return nil
            }
            let abl = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
            guard let raw = abl.first?.mData else { return nil }
            let src = raw.assumingMemoryBound(to: Float.self)
            out.frameLength = input.frameLength

            if channels == 1 {
                memcpy(dst, src, frames * MemoryLayout<Float>.size)
            } else {
                let scale = 1.0 / Float(channels)
                for i in 0..<frames {
                    var sum: Float = 0
                    let base = i * channels
                    for ch in 0..<channels {
                        sum += src[base + ch]
                    }
                    dst[i] = sum * scale
                }
            }
            return out
        }

        // Fallback for non-Float32 formats
        var conv: AVAudioConverter?
        var cachedFmt: AVAudioFormat?
        return convertToSpeechMono16k(input, cachedConverter: &conv, cachedInputFormat: &cachedFmt)
    }

    /// Converts arbitrary PCM audio into crisp 16kHz mono Float32 PCM ideal for Apple SFSpeechRecognizer.
    public static let speechFormat: AVAudioFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    public static func convertToSpeechMono16k(
        _ input: AVAudioPCMBuffer,
        cachedConverter: inout AVAudioConverter?,
        cachedInputFormat: inout AVAudioFormat?
    ) -> AVAudioPCMBuffer? {
        let target = Self.speechFormat
        if input.format.sampleRate == target.sampleRate,
           input.format.channelCount == target.channelCount,
           input.format.commonFormat == target.commonFormat,
           input.format.isInterleaved == target.isInterleaved {
            return input
        }

        let converter: AVAudioConverter
        if let existing = cachedConverter,
           let cachedFmt = cachedInputFormat,
           cachedFmt.sampleRate == input.format.sampleRate,
           cachedFmt.channelCount == input.format.channelCount,
           cachedFmt.commonFormat == input.format.commonFormat,
           cachedFmt.isInterleaved == input.format.isInterleaved {
            converter = existing
        } else {
            guard let created = AVAudioConverter(from: input.format, to: target) else {
                return nil
            }
            cachedConverter = created
            cachedInputFormat = input.format
            converter = created
        }

        let ratio = target.sampleRate / max(1, input.format.sampleRate)
        let outCapacity = AVAudioFrameCount(ceil(Double(input.frameLength) * ratio)) + 64
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outCapacity) else {
            return nil
        }

        var consumed = false
        var convError: NSError?
        let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return input
        }
        if status == .error || convError != nil {
            return nil
        }
        return outBuffer
    }
}

extension IncomingAudioCapturer: SCStreamOutput, SCStreamDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return }
        guard let pcm = Self.pcmBuffer(from: sampleBuffer), pcm.frameLength > 0 else { return }
        let level = Self.computeRMSLevel(pcm)
        onAudioBuffer?(pcm, level)
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        onCaptureStoppedWithError?(error.localizedDescription)
    }
}
