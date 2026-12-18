import AVFoundation
import CWhisper
import Foundation

/// Offline live-caption backend for Intel Macs (and any Mac without SpeechAnalyzer):
/// Silero VAD segments the call audio, Whisper (whisper.cpp) transcribes each segment.
/// Works on narrow-band telephone / ARS audio and needs no network or Apple speech service.
///
/// libwhisper.dylib is loaded at runtime with dlopen (see Sources/CWhisper), so the app still
/// builds and runs (falling back to SFSpeechRecognizer) when the library or models are not bundled.
final class WhisperCaptionBackend: CaptionStreamingBackend, @unchecked Sendable {

    // MARK: - Locating the bundled library and models

    struct ModelPaths {
        let asrModel: String
        let vadModel: String
    }

    /// Preferred Whisper models, best first. Any other ggml-*.bin in models/whisper is a fallback.
    static let preferredModels = ["ggml-large-v3-turbo-q5_0.bin", "ggml-small.bin", "ggml-base.bin"]
    static let vadModelName = "ggml-silero-v6.2.0.bin"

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
            let vad = root.appendingPathComponent(vadModelName).path
            guard fm.fileExists(atPath: vad), let asr = findWhisperModel(in: root.appendingPathComponent("whisper")) else {
                continue
            }
            return ModelPaths(asrModel: asr, vadModel: vad)
        }
        return nil
    }

    static func findWhisperModel(in dir: URL) -> String? {
        let fm = FileManager.default
        for name in preferredModels {
            let path = dir.appendingPathComponent(name).path
            if fm.fileExists(atPath: path) { return path }
        }
        let others = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix("ggml-") && $0.hasSuffix(".bin") }
            .sorted()
        return others.first.map { dir.appendingPathComponent($0).path }
    }

    static func libraryCandidates() -> [String] {
        var paths: [String] = []
        if let env = ProcessInfo.processInfo.environment["CALLSPEAK_WHISPER_LIB"] {
            paths.append(env)
        }
        if let fw = Bundle.main.privateFrameworksPath {
            paths.append((fw as NSString).appendingPathComponent("libwhisper.dylib"))
        }
        let exeDir = URL(fileURLWithPath: CommandLine.arguments.first ?? "").deletingLastPathComponent()
        paths.append(exeDir.appendingPathComponent("libwhisper.dylib").path)
        return paths
    }

    /// True when both the library and the models are present (cheap check, no loading).
    static var isBundled: Bool {
        findModels() != nil && libraryCandidates().contains { FileManager.default.fileExists(atPath: $0) }
    }

    /// Loads libwhisper once per process.
    static func loadLibrary() -> Bool {
        let candidates = libraryCandidates().filter { FileManager.default.fileExists(atPath: $0) }
        guard !candidates.isEmpty else { return false }
        let cStrings = candidates.map { strdup($0) }
        defer { cStrings.forEach { free($0) } }
        var pointers: [UnsafePointer<CChar>?] = cStrings.map { UnsafePointer($0) }
        let loaded = pointers.withUnsafeMutableBufferPointer { buf in
            cw_library_load(buf.baseAddress, Int32(buf.count))
        }
        return loaded != 0
    }

    // MARK: - State

    private let asr: OpaquePointer
    private let vad: OpaquePointer
    private let language: String
    private let onEvent: @Sendable (CaptionBackendEvent) -> Void
    private let work = DispatchQueue(label: "io.github.samheuk7.callspeak.whisper", qos: .userInitiated)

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
    private var segmenter = SpeechSegmenter()
    private var lastPartialAt: CFAbsoluteTime = 0
    private var lastPartialText = ""

    private let windowSize = Int(CW_VAD_WINDOW)
    private let partialInterval: CFTimeInterval = 1.5
    private let minPartialSamples = 16_000 // 1.0 s
    /// Skip partial decodes while this many capture blocks wait, so a slow CPU catches up.
    private let maxBacklogForPartial = 8

    /// Returns nil when the library or models are missing or fail to load.
    init?(language: String, onEvent: @escaping @Sendable (CaptionBackendEvent) -> Void) {
        guard let models = Self.findModels() else {
            NSLog("[CallSpeak] whisper.cpp: models not bundled")
            return nil
        }
        guard Self.loadLibrary() else {
            NSLog("[CallSpeak] whisper.cpp: library not bundled or failed to load")
            return nil
        }
        let threads = Int32(max(2, min(4, ProcessInfo.processInfo.activeProcessorCount / 2)))
        guard let asr = cw_asr_create(models.asrModel, threads) else {
            NSLog("[CallSpeak] whisper.cpp: failed to load Whisper model %@", models.asrModel)
            return nil
        }
        guard let vad = cw_vad_create(models.vadModel) else {
            NSLog("[CallSpeak] whisper.cpp: failed to load Silero VAD %@", models.vadModel)
            cw_asr_free(asr)
            return nil
        }
        self.asr = asr
        self.vad = vad
        self.language = language
        self.onEvent = onEvent
        NSLog("[CallSpeak] whisper.cpp %@ ready (%@)", String(cString: cw_library_version()), models.asrModel)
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
            let backlog = self.pendingBlocks
            self.lock.unlock()
            if !isStopped { self.process(samples, backlog: backlog) }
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
            for segment in segmenter.flush() {
                emitFinal(for: segment)
            }
            cw_vad_free(vad)
            cw_asr_free(asr)
        }
    }

    // MARK: - Processing (on `work`)

    private func process(_ samples: [Float], backlog: Int) {
        pending.append(contentsOf: samples)
        var offset = 0
        while pending.count - offset >= windowSize {
            let prob = pending.withUnsafeBufferPointer { buf in
                cw_vad_probability(vad, buf.baseAddress! + offset)
            }
            let window = Array(pending[offset..<(offset + windowSize)])
            offset += windowSize
            for segment in segmenter.accept(window, probability: max(0, prob)) {
                emitFinal(for: segment)
            }
        }
        if offset > 0 { pending.removeFirst(offset) }

        let now = CFAbsoluteTimeGetCurrent()
        guard segmenter.isSpeech,
              backlog <= maxBacklogForPartial,
              now - lastPartialAt >= partialInterval,
              let current = segmenter.currentSegment(),
              current.count >= minPartialSamples else { return }
        lastPartialAt = now
        let text = decode(current, partial: true)
        if !text.isEmpty, text != lastPartialText {
            lastPartialText = text
            onEvent(.volatile(text))
        }
    }

    private func emitFinal(for segment: [Float]) {
        lastPartialText = ""
        let text = decode(segment, partial: false)
        lastPartialAt = CFAbsoluteTimeGetCurrent()
        onEvent(text.isEmpty ? .volatile("") : .final(text))
    }

    private func decode(_ samples: [Float], partial: Bool) -> String {
        guard !samples.isEmpty else { return "" }
        let audioContext = partial ? Self.partialAudioContext(sampleCount: samples.count) : 0
        let raw: String = samples.withUnsafeBufferPointer { buf in
            guard let cText = cw_asr_transcribe(
                asr, buf.baseAddress, Int32(buf.count), language, Int32(audioContext), partial ? 0 : 1
            ) else { return "" }
            defer { cw_string_free(cText) }
            return String(cString: cText)
        }
        return WhisperTextFilter.clean(raw)
    }

    /// Encoder context for a partial decode: ~50 frames per second of audio plus headroom.
    /// Whisper pads every input to 30 s (1500 frames); a shorter context makes partials far cheaper.
    static func partialAudioContext(sampleCount: Int) -> Int {
        let frames = Int((Double(sampleCount) / 16_000.0 * 50.0).rounded(.up)) + 128
        return min(1500, max(256, frames))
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

// MARK: - Text cleanup

/// Drops [BLANK_AUDIO] / (음악)-style tags, filler-only results and the phrases Whisper
/// tends to produce from noise or music (learned from video subtitles).
enum WhisperTextFilter {
    static let fillerOnly: Set<String> = ["", ".", ",", "?", "!", "음", "어", "아", "네.", "음."]
    static let hallucinations: Set<String> = [
        "시청해주셔서감사합니다",
        "시청해주셔서고맙습니다",
        "구독과좋아요부탁드립니다",
        "구독과좋아요알림설정부탁드립니다",
        "다음영상에서만나요",
        "thankyouforwatching",
        "thanksforwatching",
        "pleasesubscribe",
        "subtitlesbytheamaraorgcommunity",
    ]

    static func clean(_ raw: String) -> String {
        let untagged = raw.replacingOccurrences(
            of: #"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*|♪+"#, with: " ", options: .regularExpression
        )
        let text = untagged.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if fillerOnly.contains(text) { return "" }
        let key = text.lowercased().replacingOccurrences(
            of: #"[\s.,!?~'"·…-]+"#, with: "", options: .regularExpression
        )
        if key.isEmpty || hallucinations.contains(key) || key.hasPrefix("mbc뉴스") { return "" }
        return text
    }
}

// MARK: - Speech segmentation

/// Turns per-window speech probabilities into utterances: starts a segment when speech begins
/// (with a short pre-roll), closes it after a pause, and cuts very long speech (ARS prompts).
/// Mirrors desktop/callspeak/vad.py SpeechSegmenter.
struct SpeechSegmenter {
    let threshold: Float
    let negThreshold: Float
    let minSilenceWindows: Int
    let minSpeechWindows: Int
    let maxSpeechWindows: Int
    let padWindows: Int

    private var preRoll: [[Float]] = []
    private var current: [[Float]] = []
    private(set) var isSpeech = false
    private var speechWindows = 0
    private var silenceWindows = 0

    init(
        threshold: Float = 0.45,
        minSilence: Double = 0.45,
        minSpeech: Double = 0.25,
        maxSpeech: Double = 12.0,
        pad: Double = 0.1,
        windowSize: Int = 512,
        sampleRate: Double = 16_000
    ) {
        let win = Double(windowSize) / sampleRate
        self.threshold = threshold
        negThreshold = max(threshold - 0.15, 0.01)
        minSilenceWindows = max(1, Int((minSilence / win).rounded()))
        minSpeechWindows = max(1, Int((minSpeech / win).rounded()))
        maxSpeechWindows = max(2, Int((maxSpeech / win).rounded()))
        padWindows = max(0, Int((pad / win).rounded()))
    }

    func currentSegment() -> [Float]? {
        guard isSpeech, !current.isEmpty else { return nil }
        return Array(current.joined())
    }

    mutating func accept(_ window: [Float], probability prob: Float) -> [[Float]] {
        guard isSpeech else {
            if prob >= threshold {
                isSpeech = true
                current = preRoll + [window]
                preRoll.removeAll()
                speechWindows = 1
                silenceWindows = 0
            } else if padWindows > 0 {
                preRoll.append(window)
                if preRoll.count > padWindows { preRoll.removeFirst(preRoll.count - padWindows) }
            }
            return []
        }

        current.append(window)
        if prob >= threshold {
            speechWindows += 1
            silenceWindows = 0
        } else if prob < negThreshold || silenceWindows > 0 {
            silenceWindows += 1
        }

        if silenceWindows >= minSilenceWindows {
            return close(trailingSilence: silenceWindows).map { [$0] } ?? []
        }
        if current.count >= maxSpeechWindows {
            let segment = Array(current.joined())
            current.removeAll()
            speechWindows = 0
            silenceWindows = 0
            return [segment]
        }
        return []
    }

    mutating func flush() -> [[Float]] {
        guard isSpeech else { return [] }
        return close(trailingSilence: silenceWindows).map { [$0] } ?? []
    }

    private mutating func close(trailingSilence: Int) -> [Float]? {
        let keep = max(0, current.count - max(0, trailingSilence - padWindows))
        let windows = current.prefix(keep)
        let tail = padWindows > 0 ? Array(current.suffix(padWindows)) : []
        let longEnough = speechWindows >= minSpeechWindows
        isSpeech = false
        current.removeAll()
        speechWindows = 0
        silenceWindows = 0
        preRoll = tail
        guard longEnough, !windows.isEmpty else { return nil }
        return Array(windows.joined())
    }
}
