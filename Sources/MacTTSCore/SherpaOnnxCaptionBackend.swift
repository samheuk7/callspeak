import AVFoundation
import CSherpaOnnx
import Darwin
import Foundation

/// Offline live-caption backend for Intel Macs (and any Mac without SpeechAnalyzer):
/// Silero VAD segments the call audio, SenseVoice (sherpa-onnx) transcribes each segment.
/// Works on narrow-band telephone / ARS audio and needs no network or Apple speech service.
///
/// libsherpa-onnx-c-api.dylib is loaded at runtime with dlopen, so the app still builds and
/// runs (falling back to SFSpeechRecognizer) when the library or models are not bundled.
/// The call sequence mirrors a C prototype verified against sherpa-onnx v2.0.4.
final class SherpaOnnxCaptionBackend: CaptionStreamingBackend, @unchecked Sendable {

    // MARK: - Locating the bundled library and models

    struct ModelPaths {
        let asrModel: String
        let tokens: String
        let vadModel: String
    }

    static func findModels() -> ModelPaths? {
        var roots: [URL] = []
        if let env = ProcessInfo.processInfo.environment["CALLSPEAK_MODELS_DIR"] {
            roots.append(URL(fileURLWithPath: env))
        }
        if let res = Bundle.main.resourceURL {
            roots.append(res.appendingPathComponent("models"))
        }
        let exeDir = URL(fileURLWithPath: CommandLine.arguments.first ?? "").deletingLastPathComponent()
        roots.append(exeDir.appendingPathComponent("models"))

        let fm = FileManager.default
        for root in roots {
            let asr = root.appendingPathComponent("sensevoice/model.int8.onnx").path
            let tokens = root.appendingPathComponent("sensevoice/tokens.txt").path
            let vad = root.appendingPathComponent("silero_vad.onnx").path
            if fm.fileExists(atPath: asr), fm.fileExists(atPath: tokens), fm.fileExists(atPath: vad) {
                return ModelPaths(asrModel: asr, tokens: tokens, vadModel: vad)
            }
        }
        return nil
    }

    static func libraryCandidates() -> [String] {
        var paths: [String] = []
        if let env = ProcessInfo.processInfo.environment["CALLSPEAK_SHERPA_LIB"] {
            paths.append(env)
        }
        if let fw = Bundle.main.privateFrameworksPath {
            paths.append((fw as NSString).appendingPathComponent("libsherpa-onnx-c-api.dylib"))
        }
        let exeDir = URL(fileURLWithPath: CommandLine.arguments.first ?? "").deletingLastPathComponent()
        paths.append(exeDir.appendingPathComponent("libsherpa-onnx-c-api.dylib").path)
        return paths
    }

    /// True when both the library and the models are present (cheap check, no loading).
    static var isBundled: Bool {
        findModels() != nil && libraryCandidates().contains { FileManager.default.fileExists(atPath: $0) }
    }

    // MARK: - State

    private let api: SherpaOnnxAPI
    private let recognizer: OpaquePointer
    private let vad: OpaquePointer
    private let onEvent: @Sendable (CaptionBackendEvent) -> Void
    private let work = DispatchQueue(label: "io.github.samheuk7.callspeak.sherpa", qos: .userInitiated)

    private let lock = NSLock()
    private var stopped = false
    private var pendingBlocks = 0
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?
    private static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false
    )!

    // Touched only on `work`.
    private var pending: [Float] = []
    private var speechSoFar: [Float] = []
    private var lastPartialAt: CFAbsoluteTime = 0
    private var lastPartialText = ""

    private let windowSize = 512
    private let partialInterval: CFTimeInterval = 0.9
    private let minPartialSamples = 8_000 // 0.5 s
    private static let fillerOnly: Set<String> = ["", ".", ",", "?", "!", "음", "어", "아", "네.", "음."]

    /// Returns nil when the library or models are missing or fail to load.
    init?(language: String, onEvent: @escaping @Sendable (CaptionBackendEvent) -> Void) {
        guard let models = Self.findModels() else {
            NSLog("[CallSpeak] sherpa-onnx: models not bundled")
            return nil
        }
        guard let api = SherpaOnnxAPI.load(candidates: Self.libraryCandidates()) else {
            NSLog("[CallSpeak] sherpa-onnx: library not bundled or failed to load")
            return nil
        }
        self.api = api
        self.onEvent = onEvent

        // --- Recognizer (SenseVoice) ---
        let cModel = strdup(models.asrModel)
        let cTokens = strdup(models.tokens)
        let cLang = strdup(language)
        let cProvider = strdup("cpu")
        let cDecoding = strdup("greedy_search")
        defer { free(cModel); free(cTokens); free(cLang); free(cProvider); free(cDecoding) }

        var rc = SherpaOnnxOfflineRecognizerConfig()
        rc.feat_config.sample_rate = 16_000
        rc.feat_config.feature_dim = 80
        rc.model_config.sense_voice.model = UnsafePointer(cModel)
        rc.model_config.sense_voice.language = UnsafePointer(cLang)
        rc.model_config.sense_voice.use_itn = 1
        rc.model_config.tokens = UnsafePointer(cTokens)
        rc.model_config.num_threads = Int32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)))
        rc.model_config.provider = UnsafePointer(cProvider)
        rc.decoding_method = UnsafePointer(cDecoding)

        guard let recognizer = withUnsafePointer(to: &rc, { api.createRecognizer($0) }) else {
            NSLog("[CallSpeak] sherpa-onnx: failed to create SenseVoice recognizer")
            return nil
        }
        self.recognizer = recognizer

        // --- VAD (Silero) ---
        let cVad = strdup(models.vadModel)
        defer { free(cVad) }
        var vc = SherpaOnnxVadModelConfig()
        vc.silero_vad.model = UnsafePointer(cVad)
        vc.silero_vad.threshold = 0.45
        vc.silero_vad.min_silence_duration = 0.45
        vc.silero_vad.min_speech_duration = 0.25
        vc.silero_vad.window_size = 512
        vc.silero_vad.max_speech_duration = 12.0
        vc.sample_rate = 16_000
        vc.num_threads = 1
        vc.provider = UnsafePointer(cProvider)

        guard let vad = withUnsafePointer(to: &vc, { api.createVad($0, 60.0) }) else {
            NSLog("[CallSpeak] sherpa-onnx: failed to create Silero VAD")
            api.destroyRecognizer(recognizer)
            return nil
        }
        self.vad = vad
        NSLog("[CallSpeak] sherpa-onnx SenseVoice ready (%@)", models.asrModel)
    }

    // MARK: - CaptionStreamingBackend

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        guard !stopped, buffer.frameLength > 0, pendingBlocks < 200 else {
            lock.unlock()
            return
        }
        let samples = convertTo16k(buffer)
        if !samples.isEmpty { pendingBlocks += 1 }
        lock.unlock()
        guard !samples.isEmpty else { return }

        work.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.pendingBlocks -= 1
            let isStopped = self.stopped
            self.lock.unlock()
            if !isStopped { self.process(samples) }
        }
    }

    func stop() {
        lock.lock()
        if stopped {
            lock.unlock()
            return
        }
        stopped = true
        lock.unlock()

        work.async { [self] in
            api.vadFlush(vad)
            drainSegments()
            api.destroyVad(vad)
            api.destroyRecognizer(recognizer)
        }
    }

    // MARK: - Processing (on `work`)

    private func process(_ samples: [Float]) {
        pending.append(contentsOf: samples)
        var offset = 0
        while pending.count - offset >= windowSize {
            pending.withUnsafeBufferPointer { buf in
                api.vadAccept(vad, buf.baseAddress! + offset, Int32(windowSize))
            }
            if api.vadDetected(vad) != 0 {
                speechSoFar.append(contentsOf: pending[offset..<(offset + windowSize)])
            }
            offset += windowSize
            drainSegments()
        }
        if offset > 0 { pending.removeFirst(offset) }

        let now = CFAbsoluteTimeGetCurrent()
        if api.vadDetected(vad) != 0,
           speechSoFar.count >= minPartialSamples,
           now - lastPartialAt >= partialInterval {
            lastPartialAt = now
            let text = decode(speechSoFar)
            if !text.isEmpty, text != lastPartialText {
                lastPartialText = text
                onEvent(.volatile(text))
            }
        }
    }

    private func drainSegments() {
        while api.vadEmpty(vad) == 0 {
            guard let seg = api.vadFront(vad) else {
                api.vadPop(vad)
                continue
            }
            let count = Int(seg.pointee.n)
            var samples: [Float] = []
            if count > 0, let ptr = seg.pointee.samples {
                samples = Array(UnsafeBufferPointer(start: ptr, count: count))
            }
            api.destroySegment(seg)
            api.vadPop(vad)

            speechSoFar.removeAll(keepingCapacity: true)
            lastPartialText = ""
            let text = decode(samples)
            onEvent(text.isEmpty ? .volatile("") : .final(text))
        }
    }

    private func decode(_ samples: [Float]) -> String {
        guard !samples.isEmpty, let stream = api.createStream(recognizer) else { return "" }
        defer { api.destroyStream(stream) }
        samples.withUnsafeBufferPointer { buf in
            api.acceptWaveform(stream, 16_000, buf.baseAddress, Int32(buf.count))
        }
        api.decode(recognizer, stream)
        guard let result = api.getResult(stream) else { return "" }
        defer { api.destroyResult(result) }
        guard let cText = result.pointee.text else { return "" }
        let text = String(cString: cText)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        return Self.fillerOnly.contains(text) ? "" : text
    }

    // MARK: - Resampling (called under `lock` on the capture thread)

    private func convertTo16k(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let target = Self.targetFormat
        let source: AVAudioPCMBuffer
        if buffer.format == target {
            source = buffer
        } else {
            if converter == nil || converterInputFormat != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: target)
                converterInputFormat = buffer.format
            }
            guard let converter else { return [] }
            let ratio = target.sampleRate / buffer.format.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
            var supplied = false
            var error: NSError?
            let status = converter.convert(to: out, error: &error) { _, outStatus in
                if supplied {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                supplied = true
                outStatus.pointee = .haveData
                return buffer
            }
            guard status != .error else { return [] }
            source = out
        }
        guard let ch = source.floatChannelData?[0], source.frameLength > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: ch, count: Int(source.frameLength)))
    }
}

// MARK: - dlopen'd sherpa-onnx C API

/// Function table resolved from libsherpa-onnx-c-api.dylib with dlsym.
/// Opaque C handles (recognizer, stream, VAD) are imported by Swift as OpaquePointer.
final class SherpaOnnxAPI: @unchecked Sendable {
    typealias CreateRecognizer = @convention(c) (UnsafePointer<SherpaOnnxOfflineRecognizerConfig>?) -> OpaquePointer?
    typealias DestroyHandle = @convention(c) (OpaquePointer?) -> Void
    typealias CreateStream = @convention(c) (OpaquePointer?) -> OpaquePointer?
    typealias AcceptWaveform = @convention(c) (OpaquePointer?, Int32, UnsafePointer<Float>?, Int32) -> Void
    typealias Decode = @convention(c) (OpaquePointer?, OpaquePointer?) -> Void
    typealias GetResult = @convention(c) (OpaquePointer?) -> UnsafePointer<SherpaOnnxOfflineRecognizerResult>?
    typealias DestroyResult = @convention(c) (UnsafePointer<SherpaOnnxOfflineRecognizerResult>?) -> Void
    typealias CreateVad = @convention(c) (UnsafePointer<SherpaOnnxVadModelConfig>?, Float) -> OpaquePointer?
    typealias VadAccept = @convention(c) (OpaquePointer?, UnsafePointer<Float>?, Int32) -> Void
    typealias VadQuery = @convention(c) (OpaquePointer?) -> Int32
    typealias VadFront = @convention(c) (OpaquePointer?) -> UnsafePointer<SherpaOnnxSpeechSegment>?
    typealias DestroySegment = @convention(c) (UnsafePointer<SherpaOnnxSpeechSegment>?) -> Void

    let createRecognizer: CreateRecognizer
    let destroyRecognizer: DestroyHandle
    let createStream: CreateStream
    let destroyStream: DestroyHandle
    let acceptWaveform: AcceptWaveform
    let decode: Decode
    let getResult: GetResult
    let destroyResult: DestroyResult
    let createVad: CreateVad
    let destroyVad: DestroyHandle
    let vadAccept: VadAccept
    let vadEmpty: VadQuery
    let vadDetected: VadQuery
    let vadPop: DestroyHandle
    let vadFront: VadFront
    let destroySegment: DestroySegment
    let vadFlush: DestroyHandle

    private static let shared = NSLock()
    private static var cached: SherpaOnnxAPI?

    static func load(candidates: [String]) -> SherpaOnnxAPI? {
        shared.lock()
        defer { shared.unlock() }
        if let cached { return cached }
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            guard let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
                NSLog("[CallSpeak] dlopen failed for %@: %@", path, dlerror().map { String(cString: $0) } ?? "unknown error")
                continue
            }
            if let api = SherpaOnnxAPI(handle: handle) {
                cached = api
                return api
            }
            dlclose(handle)
        }
        return nil
    }

    private init?(handle: UnsafeMutableRawPointer) {
        func sym<T>(_ name: String, _ type: T.Type) -> T? {
            guard let p = dlsym(handle, name) else {
                NSLog("[CallSpeak] sherpa-onnx symbol missing: %@", name)
                return nil
            }
            return unsafeBitCast(p, to: type)
        }
        guard
            let createRecognizer = sym("SherpaOnnxCreateOfflineRecognizer", CreateRecognizer.self),
            let destroyRecognizer = sym("SherpaOnnxDestroyOfflineRecognizer", DestroyHandle.self),
            let createStream = sym("SherpaOnnxCreateOfflineStream", CreateStream.self),
            let destroyStream = sym("SherpaOnnxDestroyOfflineStream", DestroyHandle.self),
            let acceptWaveform = sym("SherpaOnnxAcceptWaveformOffline", AcceptWaveform.self),
            let decode = sym("SherpaOnnxDecodeOfflineStream", Decode.self),
            let getResult = sym("SherpaOnnxGetOfflineStreamResult", GetResult.self),
            let destroyResult = sym("SherpaOnnxDestroyOfflineRecognizerResult", DestroyResult.self),
            let createVad = sym("SherpaOnnxCreateVoiceActivityDetector", CreateVad.self),
            let destroyVad = sym("SherpaOnnxDestroyVoiceActivityDetector", DestroyHandle.self),
            let vadAccept = sym("SherpaOnnxVoiceActivityDetectorAcceptWaveform", VadAccept.self),
            let vadEmpty = sym("SherpaOnnxVoiceActivityDetectorEmpty", VadQuery.self),
            let vadDetected = sym("SherpaOnnxVoiceActivityDetectorDetected", VadQuery.self),
            let vadPop = sym("SherpaOnnxVoiceActivityDetectorPop", DestroyHandle.self),
            let vadFront = sym("SherpaOnnxVoiceActivityDetectorFront", VadFront.self),
            let destroySegment = sym("SherpaOnnxDestroySpeechSegment", DestroySegment.self),
            let vadFlush = sym("SherpaOnnxVoiceActivityDetectorFlush", DestroyHandle.self)
        else {
            return nil
        }
        self.createRecognizer = createRecognizer
        self.destroyRecognizer = destroyRecognizer
        self.createStream = createStream
        self.destroyStream = destroyStream
        self.acceptWaveform = acceptWaveform
        self.decode = decode
        self.getResult = getResult
        self.destroyResult = destroyResult
        self.createVad = createVad
        self.destroyVad = destroyVad
        self.vadAccept = vadAccept
        self.vadEmpty = vadEmpty
        self.vadDetected = vadDetected
        self.vadPop = vadPop
        self.vadFront = vadFront
        self.destroySegment = destroySegment
        self.vadFlush = vadFlush
    }
}
