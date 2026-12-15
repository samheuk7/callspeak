import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Lock-protected stereo Float32 ring buffer for safely bridging real microphone capture
/// into a separate Core Audio output engine without requiring an Aggregate Device.
public final class StereoAudioRingBuffer {
    private let lock = NSLock()
    private let capacityFrames: Int
    private var left: [Float]
    private var right: [Float]
    private var readIndex = 0
    private var writeIndex = 0
    private var availableFrames = 0

    public init(capacityFrames: Int = 48_000) {
        self.capacityFrames = max(4096, capacityFrames)
        self.left = [Float](repeating: 0, count: self.capacityFrames)
        self.right = [Float](repeating: 0, count: self.capacityFrames)
    }

    public func reset() {
        lock.lock()
        readIndex = 0
        writeIndex = 0
        availableFrames = 0
        lock.unlock()
    }

    public func write(left srcL: UnsafePointer<Float>, right srcR: UnsafePointer<Float>, frameCount: Int) {
        guard frameCount > 0 else { return }
        lock.lock()
        defer { lock.unlock() }

        // If incoming frames exceed remaining space, drop oldest unread frames to keep latency low.
        let freeSpace = capacityFrames - availableFrames
        if frameCount > freeSpace {
            let toDrop = min(availableFrames, frameCount - freeSpace)
            readIndex = (readIndex + toDrop) % capacityFrames
            availableFrames -= toDrop
        }

        let framesToWrite = min(frameCount, capacityFrames)
        let startOffset = frameCount - framesToWrite
        for i in 0..<framesToWrite {
            let idx = (writeIndex + i) % capacityFrames
            left[idx] = srcL[startOffset + i]
            right[idx] = srcR[startOffset + i]
        }
        writeIndex = (writeIndex + framesToWrite) % capacityFrames
        availableFrames += framesToWrite
    }

    public func read(left dstL: UnsafeMutablePointer<Float>, right dstR: UnsafeMutablePointer<Float>, frameCount: Int) {
        guard frameCount > 0 else { return }
        lock.lock()
        let toRead = min(frameCount, availableFrames)
        for i in 0..<toRead {
            let idx = (readIndex + i) % capacityFrames
            dstL[i] = left[idx]
            dstR[i] = right[idx]
        }
        readIndex = (readIndex + toRead) % capacityFrames
        availableFrames -= toRead
        lock.unlock()

        if toRead < frameCount {
            for i in toRead..<frameCount {
                dstL[i] = 0
                dstR[i] = 0
            }
        }
    }
}

public enum AudioRoutingError: LocalizedError {
    case audioUnitUnavailable(String)
    case deviceBindingFailed(String, OSStatus)
    case engineStartFailed(String, String)
    case formatConversionFailed
    case noActiveOutputEngine

    public var errorDescription: String? {
        switch self {
        case .audioUnitUnavailable(let name):
            return "오디오 장치 '\(name)'의 출력 유닛을 초기화할 수 없습니다."
        case .deviceBindingFailed(let name, let status):
            return "오디오 장치 '\(name)' 연결에 실패했습니다 (OSStatus: \(status))."
        case .engineStartFailed(let name, let detail):
            return "오디오 엔진('\(name)') 시작 실패: \(detail)"
        case .formatConversionFailed:
            return "TTS 음성 버퍼 포맷 변환에 실패했습니다."
        case .noActiveOutputEngine:
            return "활성화된 오디오 출력 엔진이 없습니다. 출력 장치를 다시 확인해 주세요."
        }
    }
}

/// Manages Core Audio output device binding for a single target AudioDeviceID.
/// Optionally mixes a live microphone source node (used ONLY on the virtual call output, never on local monitor).
final class SingleDeviceOutputEngine {
    let deviceID: AudioDeviceID
    let deviceName: String
    let standardFormat: AVAudioFormat

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let ttsMixer = AVAudioMixerNode()
    private var micSourceNode: AVAudioSourceNode?
    private let micMixer = AVAudioMixerNode()
    private var isStarted = false
    private let includesMicSource: Bool
    private var hasLevelTap = false

    init(
        deviceID: AudioDeviceID,
        deviceName: String,
        standardFormat: AVAudioFormat,
        micRingBuffer: StereoAudioRingBuffer?
    ) throws {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.standardFormat = standardFormat
        self.includesMicSource = (micRingBuffer != nil)

        // Bind Core Audio output device BEFORE preparing/starting the engine.
        guard let outputUnit = engine.outputNode.audioUnit else {
            throw AudioRoutingError.audioUnitUnavailable(deviceName)
        }
        var targetID = deviceID
        let status = AudioUnitSetProperty(
            outputUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &targetID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else {
            throw AudioRoutingError.deviceBindingFailed(deviceName, status)
        }

        engine.attach(playerNode)
        engine.attach(ttsMixer)
        engine.connect(playerNode, to: ttsMixer, format: standardFormat)
        engine.connect(ttsMixer, to: engine.mainMixerNode, format: standardFormat)

        if let ringBuffer = micRingBuffer {
            let source = AVAudioSourceNode(format: standardFormat) { _, _, frameCount, audioBufferList -> OSStatus in
                let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
                guard abl.count >= 2,
                      let dstL = abl[0].mData?.assumingMemoryBound(to: Float.self),
                      let dstR = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
                    return noErr
                }
                ringBuffer.read(left: dstL, right: dstR, frameCount: Int(frameCount))
                return noErr
            }
            self.micSourceNode = source
            engine.attach(source)
            engine.attach(micMixer)
            engine.connect(source, to: micMixer, format: standardFormat)
            engine.connect(micMixer, to: engine.mainMixerNode, format: standardFormat)
        }

        let hwFormat = engine.outputNode.outputFormat(forBus: 0)
        if hwFormat.sampleRate > 0 && hwFormat.channelCount > 0 {
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        }
        engine.prepare()
    }

    func startIfNeeded() throws {
        if !engine.isRunning {
            do {
                try engine.start()
                isStarted = true
            } catch {
                throw AudioRoutingError.engineStartFailed(deviceName, error.localizedDescription)
            }
        }
    }

    func setTTSVolume(_ volume: Float) {
        ttsMixer.outputVolume = max(0, min(1, volume))
    }

    func setMicVolume(_ volume: Float) {
        guard includesMicSource else { return }
        micMixer.outputVolume = max(0, min(1, volume))
    }

    func setLevelTap(_ onLevel: ((Float) -> Void)?) {
        if hasLevelTap {
            ttsMixer.removeTap(onBus: 0)
            hasLevelTap = false
        }
        guard let onLevel else { return }
        ttsMixer.installTap(onBus: 0, bufferSize: 2048, format: standardFormat) { buffer, _ in
            let level = AudioOutputRouter.computeRMSLevel(buffer)
            onLevel(level)
        }
        hasLevelTap = true
    }

    func scheduleBuffer(_ buffer: AVAudioPCMBuffer, completion: (() -> Void)? = nil) throws {
        try startIfNeeded()
        playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
            completion?()
        }
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    func pauseTTS() {
        if playerNode.isPlaying {
            playerNode.pause()
        }
    }

    func resumeTTS() throws {
        try startIfNeeded()
        if !playerNode.isPlaying {
            playerNode.play()
        }
    }

    func stopTTSOnly() {
        playerNode.stop()
        playerNode.reset()
    }

    func stopAll() {
        setLevelTap(nil)
        playerNode.stop()
        playerNode.reset()
        if isStarted || engine.isRunning {
            engine.stop()
            isStarted = false
        }
    }
}

/// Captures real physical microphone input from a specific Core Audio input device
/// and feeds resampled 48kHz stereo Float32 samples into the ring buffer.
final class MicCaptureEngine {
    let deviceID: AudioDeviceID
    let deviceName: String

    private let engine = AVAudioEngine()
    private let standardFormat: AVAudioFormat
    private let ringBuffer: StereoAudioRingBuffer
    private let onLevel: (Float) -> Void
    private var isRunning = false

    init(
        deviceID: AudioDeviceID,
        deviceName: String,
        standardFormat: AVAudioFormat,
        ringBuffer: StereoAudioRingBuffer,
        onLevel: @escaping (Float) -> Void
    ) throws {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.standardFormat = standardFormat
        self.ringBuffer = ringBuffer
        self.onLevel = onLevel

        guard let inputUnit = engine.inputNode.audioUnit else {
            throw AudioRoutingError.audioUnitUnavailable(deviceName)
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
            throw AudioRoutingError.deviceBindingFailed(deviceName, status)
        }
    }

    func start() throws {
        guard !isRunning else { return }
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0 && hwFormat.channelCount > 0 else {
            throw AudioRoutingError.engineStartFailed(deviceName, "유효한 마이크 오디오 포맷이 없습니다.")
        }

        let converter = AVAudioConverter(from: hwFormat, to: standardFormat)
        let ring = self.ringBuffer
        let levelCb = self.onLevel
        let stdFormat = self.standardFormat

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { pcm, _ in
            guard pcm.frameLength > 0 else { return }
            let converted: AVAudioPCMBuffer
            if let conv = converter,
               let outBuf = AudioOutputRouter.convert(buffer: pcm, using: conv, targetFormat: stdFormat) {
                converted = outBuf
            } else {
                return
            }
            guard let channels = converted.floatChannelData else { return }
            let n = Int(converted.frameLength)
            let ch0 = channels[0]
            let ch1 = converted.format.channelCount > 1 ? channels[1] : channels[0]
            ring.write(left: ch0, right: ch1, frameCount: n)

            var sumSq: Float = 0
            for i in 0..<n {
                let s = ch0[i]
                sumSq += s * s
            }
            let rms = sqrt(sumSq / Float(max(1, n)))
            levelCb(min(1.0, rms * 3.5))
        }

        engine.prepare()
        do {
            try engine.start()
            isRunning = true
        } catch {
            inputNode.removeTap(onBus: 0)
            throw AudioRoutingError.engineStartFailed(deviceName, error.localizedDescription)
        }
    }

    func stop() {
        if isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            isRunning = false
        }
        ringBuffer.reset()
        onLevel(0)
    }
}

/// Routes synthesized TTS PCM buffers to:
/// - Local monitor speaker (Preview mode or Monitoring ON)
/// - Virtual Call Output device (Call TTS-Only or Mixed mode)
/// - Optional Real Microphone capture mixed strictly into the Call Output (NEVER local monitor).
public final class AudioOutputRouter {
    public static let standardSampleRate: Double = 48_000
    public let standardFormat: AVAudioFormat

    public var onTTSLevelChanged: ((Float) -> Void)?
    public var onMicLevelChanged: ((Float) -> Void)?

    private var callEngine: SingleDeviceOutputEngine?
    private var monitorEngine: SingleDeviceOutputEngine?
    private var micCaptureEngine: MicCaptureEngine?
    private let micRingBuffer = StereoAudioRingBuffer(capacityFrames: 48_000)

    private var activeCallDeviceID: AudioDeviceID?
    private var activeMonitorDeviceID: AudioDeviceID?
    private var activeMicDeviceID: AudioDeviceID?
    private var activeUsesMic = false

    private var ttsVolume: Float = 0.9
    private var micVolume: Float = 0.85
    private var cachedSpeechConverter: AVAudioConverter?
    private var cachedSpeechInputFormat: AVAudioFormat?

    public init() {
        self.standardFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: AudioOutputRouter.standardSampleRate,
            channels: 2,
            interleaved: false
        )!
    }

    public func configure(
        mode: OutputMode,
        virtualOutputDevice: AudioDeviceInfo?,
        monitorDevice: AudioDeviceInfo?,
        microphoneDevice: AudioDeviceInfo?,
        enableMonitoring: Bool,
        ttsVolume: Float,
        micVolume: Float
    ) throws {
        self.ttsVolume = ttsVolume
        self.micVolume = micVolume

        let wantCallID: AudioDeviceID? = mode.sendsToCall ? virtualOutputDevice?.deviceID : nil
        let wantMonitorID: AudioDeviceID? = (!mode.sendsToCall || enableMonitoring) ? monitorDevice?.deviceID : nil
        let wantMicID: AudioDeviceID? = mode.usesRealMicrophone ? microphoneDevice?.deviceID : nil

        // Rebuild call engine only if device or mic-mixing topology changed.
        if activeCallDeviceID != wantCallID || activeUsesMic != (wantMicID != nil) {
            callEngine?.stopAll()
            callEngine = nil
            activeCallDeviceID = nil
            activeUsesMic = false

            if let callID = wantCallID, let callDev = virtualOutputDevice {
                let eng = try SingleDeviceOutputEngine(
                    deviceID: callID,
                    deviceName: callDev.name,
                    standardFormat: standardFormat,
                    micRingBuffer: wantMicID != nil ? micRingBuffer : nil
                )
                eng.setTTSVolume(ttsVolume)
                eng.setMicVolume(micVolume)
                callEngine = eng
                activeCallDeviceID = callID
                activeUsesMic = (wantMicID != nil)
            }
        }

        // Rebuild monitor engine only if monitor device changed (never attaches mic source).
        let effectiveMonitorID = (wantMonitorID == wantCallID) ? nil : wantMonitorID
        if activeMonitorDeviceID != effectiveMonitorID {
            monitorEngine?.stopAll()
            monitorEngine = nil
            activeMonitorDeviceID = nil

            if let monID = effectiveMonitorID, let monDev = monitorDevice {
                let eng = try SingleDeviceOutputEngine(
                    deviceID: monID,
                    deviceName: monDev.name,
                    standardFormat: standardFormat,
                    micRingBuffer: nil
                )
                eng.setTTSVolume(ttsVolume)
                monitorEngine = eng
                activeMonitorDeviceID = monID
            }
        }

        // Rebuild real microphone capture only if mic device changed.
        if activeMicDeviceID != wantMicID {
            micCaptureEngine?.stop()
            micCaptureEngine = nil
            activeMicDeviceID = nil

            if let micID = wantMicID, let micDev = microphoneDevice {
                let cap = try MicCaptureEngine(
                    deviceID: micID,
                    deviceName: micDev.name,
                    standardFormat: standardFormat,
                    ringBuffer: micRingBuffer,
                    onLevel: { [weak self] level in
                        self?.onMicLevelChanged?(level)
                    }
                )
                try cap.start()
                try callEngine?.startIfNeeded()
                micCaptureEngine = cap
                activeMicDeviceID = micID
            }
        }

        callEngine?.setTTSVolume(ttsVolume)
        callEngine?.setMicVolume(micVolume)
        monitorEngine?.setTTSVolume(ttsVolume)

        // Tap real-time TTS output level on the primary active engine so the UI meter
        // tracks actual audible playback rather than instantaneous synthesis bursts.
        let levelHandler: (Float) -> Void = { [weak self] level in
            self?.onTTSLevelChanged?(level)
        }
        if let callEngine {
            callEngine.setLevelTap(levelHandler)
            monitorEngine?.setLevelTap(nil)
        } else if let monitorEngine {
            monitorEngine.setLevelTap(levelHandler)
        }
    }

    public func updateVolumes(ttsVolume: Float, micVolume: Float) {
        self.ttsVolume = ttsVolume
        self.micVolume = micVolume
        callEngine?.setTTSVolume(ttsVolume)
        callEngine?.setMicVolume(micVolume)
        monitorEngine?.setTTSVolume(ttsVolume)

        // Tap real-time TTS output level on the primary active engine so the UI meter
        // tracks actual audible playback rather than instantaneous synthesis bursts.
        let levelHandler: (Float) -> Void = { [weak self] level in
            self?.onTTSLevelChanged?(level)
        }
        if let callEngine {
            callEngine.setLevelTap(levelHandler)
            monitorEngine?.setLevelTap(nil)
        } else if let monitorEngine {
            monitorEngine.setLevelTap(levelHandler)
        }
    }

    /// Converts an incoming AVSpeechSynthesizer PCM buffer into standard 48kHz stereo Float32
    /// and schedules it onto active output engines.
    public func enqueueSpeechBuffer(_ rawBuffer: AVAudioPCMBuffer, onPlayed: (() -> Void)? = nil) throws {
        guard callEngine != nil || monitorEngine != nil else {
            throw AudioRoutingError.noActiveOutputEngine
        }
        guard let stereoBuffer = convertToStandardStereo(rawBuffer) else {
            throw AudioRoutingError.formatConversionFailed
        }
        if stereoBuffer.frameLength == 0 {
            onPlayed?()
            return
        }

        if let callEngine, let monitorEngine {
            // Schedule on both; fire completion on callEngine (primary call path).
            try callEngine.scheduleBuffer(stereoBuffer, completion: onPlayed)
            try monitorEngine.scheduleBuffer(stereoBuffer, completion: nil)
        } else if let callEngine {
            try callEngine.scheduleBuffer(stereoBuffer, completion: onPlayed)
        } else if let monitorEngine {
            try monitorEngine.scheduleBuffer(stereoBuffer, completion: onPlayed)
        }
    }

    public func pauseTTS() {
        callEngine?.pauseTTS()
        monitorEngine?.pauseTTS()
        onTTSLevelChanged?(0)
    }

    public func resumeTTS() throws {
        try callEngine?.resumeTTS()
        try monitorEngine?.resumeTTS()
    }

    /// Stops only queued/playing TTS audio on existing engines without tearing down configured devices.
    public func flushTTSPlayback() {
        callEngine?.stopTTSOnly()
        monitorEngine?.stopTTSOnly()
        cachedSpeechConverter?.reset()
        onTTSLevelChanged?(0)
    }

    public func stopTTSPlayback(keepMicBridgeActive: Bool) {
        flushTTSPlayback()
        if !keepMicBridgeActive {
            stopAll()
        }
    }

    public func stopAll() {
        micCaptureEngine?.stop()
        micCaptureEngine = nil
        activeMicDeviceID = nil

        callEngine?.stopAll()
        callEngine = nil
        activeCallDeviceID = nil
        activeUsesMic = false

        monitorEngine?.stopAll()
        monitorEngine = nil
        activeMonitorDeviceID = nil

        cachedSpeechConverter = nil
        cachedSpeechInputFormat = nil

        onTTSLevelChanged?(0)
        onMicLevelChanged?(0)
    }

    public func convertToStandardStereo(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if input.format.sampleRate == standardFormat.sampleRate,
           input.format.channelCount == standardFormat.channelCount,
           input.format.commonFormat == .pcmFormatFloat32,
           !input.format.isInterleaved {
            return input
        }
        let converter: AVAudioConverter
        if let existing = cachedSpeechConverter,
           let cachedFmt = cachedSpeechInputFormat,
           cachedFmt.sampleRate == input.format.sampleRate,
           cachedFmt.channelCount == input.format.channelCount,
           cachedFmt.commonFormat == input.format.commonFormat,
           cachedFmt.isInterleaved == input.format.isInterleaved {
            converter = existing
        } else {
            guard let created = AVAudioConverter(from: input.format, to: standardFormat) else {
                return nil
            }
            cachedSpeechConverter = created
            cachedSpeechInputFormat = input.format
            converter = created
        }
        return Self.convert(buffer: input, using: converter, targetFormat: standardFormat)
    }

    public static func convert(
        buffer input: AVAudioPCMBuffer,
        using converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let ratio = targetFormat.sampleRate / max(1, input.format.sampleRate)
        let outCapacity = AVAudioFrameCount(ceil(Double(input.frameLength) * ratio)) + 64
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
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
        if outBuffer.frameLength == 0 {
            return outBuffer
        }

        // If source was mono, mirror channel 0 into channel 1 so both L & R carry identical clean speech.
        if input.format.channelCount == 1,
           targetFormat.channelCount == 2,
           let channels = outBuffer.floatChannelData {
            let n = Int(outBuffer.frameLength)
            memcpy(channels[1], channels[0], n * MemoryLayout<Float>.size)
        }
        return outBuffer
    }

    public static func computeRMSLevel(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        let ptr = data[0]
        var sumSq: Float = 0
        for i in 0..<n {
            let s = ptr[i]
            sumSq += s * s
        }
        let rms = sqrt(sumSq / Float(n))
        return min(1.0, rms * 3.0)
    }
}
