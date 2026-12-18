import AVFoundation
import CoreAudio
import Foundation
import Speech

/// Tells whether Apple speech recognition for a language runs on this Mac or on Apple's servers.
public enum SpeechRecognitionPrivacy {
    /// `true` when on-device recognition isn't available for this language (for example on Intel Macs),
    /// so live captions and dictation send audio to Apple's speech recognition service.
    public static func usesAppleServer(for language: CaptionLanguage) -> Bool {
        guard let recognizer = SFSpeechRecognizer(locale: language.locale) else { return false }
        return !recognizer.supportsOnDeviceRecognition
    }
}

/// Pure helper for deduplicating and normalizing live STT utterance commits.
public enum LiveCaptionTextAccumulator {
    public static func clean(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func shouldCommit(candidate: String, lastCommitted: String?, elapsedSinceLastCommit: TimeInterval) -> Bool {
        let cleaned = clean(candidate)
        guard !cleaned.isEmpty else { return false }
        if let last = lastCommitted, cleaned == last, elapsedSinceLastCommit < 3.0 {
            return false
        }
        return true
    }
}

/// Thread-safe bridge between the realtime Core Audio capture thread and SFSpeechAudioBufferRecognitionRequest.
private final class AudioRequestBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var activeRequest: SFSpeechAudioBufferRecognitionRequest?
    private var analyzerBackend: CaptionStreamingBackend?
    private var lastLevelEmitTime: CFAbsoluteTime = 0
    /// Touched only on the capture thread; reset is requested via the flag below.
    private let enhancer = StreamingDialogueEnhancer()
    private var needsEnhancerReset = true

    func setAnalyzerBackend(_ backend: CaptionStreamingBackend?) {
        lock.lock()
        analyzerBackend = backend
        lock.unlock()
    }

    func setActiveRequest(_ request: SFSpeechAudioBufferRecognitionRequest?) -> SFSpeechAudioBufferRecognitionRequest? {
        lock.lock()
        let previous = activeRequest
        activeRequest = request
        lock.unlock()
        return previous
    }

    func resetConverter() {
        lock.lock()
        lastLevelEmitTime = 0
        needsEnhancerReset = true
        lock.unlock()
    }

    func append(buffer: AVAudioPCMBuffer) {
        lock.lock()
        let request = activeRequest
        let backend = analyzerBackend
        let reset = needsEnhancerReset
        needsEnhancerReset = false
        lock.unlock()

        guard request != nil || backend != nil else { return }
        if reset { enhancer.reset() }

        guard let prepared = IncomingAudioCapturer.prepareFastSpeechBuffer(buffer), prepared.frameLength > 0 else { return }
        // Strix-derived dialogue boost: high-pass + soft AGC + limiter for quiet/band-limited phone & ARS audio.
        let enhanced = enhancer.process(prepared) ?? prepared

        if let backend {
            backend.append(enhanced)
        } else if let request {
            request.append(enhanced)
        }
    }

    /// Throttle UI meter callbacks to ~16Hz so MainActor never gets congested during live streaming.
    func shouldEmitLevelNow(minInterval: CFTimeInterval = 0.06) -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        if now - lastLevelEmitTime >= minInterval {
            lastLevelEmitTime = now
            return true
        }
        return false
    }
}

/// Real-time incoming call Speech-to-Text (STT) engine.
/// Captures remote caller audio (via Core Audio Process Tap / ScreenCaptureKit / Input Device)
/// and streams it through Apple's Speech framework with automatic utterance segmentation
/// and seamless task rotation for unlimited call durations.
@MainActor
public final class LiveCaptionEngine {
    public var onStatusChanged: ((LiveCaptionStatus) -> Void)?
    public var onPartialTextChanged: ((String) -> Void)?
    public var onFinalUtterance: ((String) -> Void)?
    public var onAudioLevelChanged: ((Float) -> Void)?
    public var onSilenceHintChanged: ((Bool) -> Void)?

    public private(set) var status: LiveCaptionStatus = .idle {
        didSet {
            if status != oldValue {
                onStatusChanged?(status)
            }
        }
    }

    public private(set) var livePartialText: String = "" {
        didSet {
            if livePartialText != oldValue {
                onPartialTextChanged?(livePartialText)
            }
        }
    }

    public private(set) var speechAuthorizationStatus: SFSpeechRecognizerAuthorizationStatus = SFSpeechRecognizer.authorizationStatus()

    private let capturer = IncomingAudioCapturer()
    private let audioBridge = AudioRequestBridge()

    private var recognizer: SFSpeechRecognizer?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var currentLanguage: CaptionLanguage = .korean
    private var currentSource: CaptionAudioSource = .systemAudio
    private var appLanguage: AppLanguage = .korean

    private var isListening = false
    private var sessionGeneration: UInt64 = 0
    private var taskStartedAt: Date = Date()
    private var lastPartialUpdatedAt: Date?
    private var listeningStartedAt: Date = Date()
    private var hasHeardNonSilentAudio = false
    private var didEmitSilenceHint = false
    private var lastCommittedText: String?
    private var lastCommittedAt: Date = .distantPast
    private var watchdogTimer: Timer?

    /// Streaming backend (macOS 26 SpeechAnalyzer or offline sherpa-onnx). nil when using SFSpeechRecognizer.
    private var analyzerBackend: CaptionStreamingBackend?
    private var analyzerFinalizedText = ""
    private var analyzerVolatileText = ""
    /// Invalidates in-flight async starts when stop()/start() is called again.
    private var startRequestID: UInt64 = 0
    /// Commit long uninterrupted speech (e.g. ARS prompts) into the log once finalized text grows this long.
    private let analyzerMaxPendingCharacters = 140

    /// Which recognizer is active: "SpeechAnalyzer", "sherpa-onnx SenseVoice" or "SFSpeechRecognizer".
    public private(set) var activeRecognizerName: String = ""
    private var usingAnalyzer: Bool { analyzerBackend != nil }

    /// Rotate server-assisted tasks safely before Apple's ~60s continuous limit.
    private let maxTaskDurationSeconds: TimeInterval = 48.0
    /// Commit a spoken phrase into the transcript log after this much pause in speech updates.
    private let utterancePauseSeconds: TimeInterval = 2.6

    public init() {
        let bridge = self.audioBridge
        capturer.onAudioBuffer = { [weak self] buffer, level in
            bridge.append(buffer: buffer)
            guard bridge.shouldEmitLevelNow() else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isListening else { return }
                self.onAudioLevelChanged?(level)
                if level > 0.004 && !self.hasHeardNonSilentAudio {
                    self.hasHeardNonSilentAudio = true
                    if self.didEmitSilenceHint {
                        self.didEmitSilenceHint = false
                        self.onSilenceHintChanged?(false)
                    }
                }
            }
        }
        capturer.onCaptureStoppedWithError = { [weak self] detail in
            Task { @MainActor [weak self] in
                guard let self, self.isListening else { return }
                self.stop()
                self.status = .error(detail)
            }
        }
    }

    public func refreshAuthorizationStatus() {
        speechAuthorizationStatus = SFSpeechRecognizer.authorizationStatus()
    }

    public func start(
        language: CaptionLanguage,
        source: CaptionAudioSource,
        inputDevice: AudioDeviceInfo?,
        appLanguage: AppLanguage
    ) {
        self.currentLanguage = language
        self.currentSource = source
        self.appLanguage = appLanguage

        stop(resetStatus: false)
        status = .starting
        let requestID = startRequestID

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.startAsync(language: language, source: source, inputDevice: inputDevice, requestID: requestID)
        }
    }

    public func stop(resetStatus: Bool = true) {
        if !livePartialText.isEmpty {
            commitCurrentPartialIfNeeded()
        }

        isListening = false
        sessionGeneration &+= 1
        startRequestID &+= 1
        watchdogTimer?.invalidate()
        watchdogTimer = nil

        capturer.stop()
        teardownRecognitionTask()
        teardownAnalyzerBackend()
        audioBridge.resetConverter()
        activeRecognizerName = ""

        livePartialText = ""
        hasHeardNonSilentAudio = false
        if didEmitSilenceHint {
            didEmitSilenceHint = false
            onSilenceHintChanged?(false)
        }
        onAudioLevelChanged?(0)

        if resetStatus {
            status = .idle
        }
    }

    // MARK: - Internal Startup

    private func startAsync(
        language: CaptionLanguage,
        source: CaptionAudioSource,
        inputDevice: AudioDeviceInfo?,
        requestID: UInt64
    ) async {
        let auth = await ensureSpeechAuthorization()
        guard requestID == startRequestID else { return }
        speechAuthorizationStatus = auth
        guard auth == .authorized else {
            let msg = appLanguage == .english
                ? "Speech Recognition permission required. Allow CallSpeak in System Settings > Privacy & Security > Speech Recognition."
                : "음성 인식 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 음성 인식에서 CallSpeak을 허용해 주세요."
            status = .permissionRequired(msg)
            return
        }

        // Prefer the macOS 26 SpeechAnalyzer with the system's on-device language model.
        // It keeps one continuous session, which recognizes uninterrupted machine voices (ARS/IVR)
        // far better than SFSpeechRecognizer's 48s / 2.6s task rotation. Falls back automatically.
        // Engine order: macOS 26 SpeechAnalyzer -> offline sherpa-onnx SenseVoice -> SFSpeechRecognizer.
        // Override for testing: `defaults write io.github.samheuk7.callspeak captionEngine sherpa`
        // (values: auto | apple | sherpa | sfspeech) or the CALLSPEAK_CAPTION_ENGINE env var.
        let preference = Self.captionEnginePreference()
        var analyzerStarted = false
        if preference == "auto" || preference == "apple" {
            if #available(macOS 26.0, *) {
                analyzerStarted = await startAnalyzerBackend(language: language, requestID: requestID)
                guard requestID == startRequestID else { return }
            }
        }
        if !analyzerStarted && (preference == "auto" || preference == "sherpa") {
            analyzerStarted = await startSherpaBackend(language: language, requestID: requestID)
            guard requestID == startRequestID else { return }
        }

        if !analyzerStarted {
            guard let speechRecognizer = SFSpeechRecognizer(locale: language.locale) else {
                let msg = appLanguage == .english
                    ? "Speech recognizer is unavailable for \(language.rawValue)."
                    : "\(language.rawValue) 음성 인식기를 초기화할 수 없습니다."
                status = .error(msg)
                return
            }

            guard speechRecognizer.isAvailable else {
                let msg = appLanguage == .english
                    ? "Speech recognition service is currently unavailable. Check your network or macOS Dictation settings."
                    : "음성 인식 서비스를 현재 사용할 수 없습니다. 인터넷 연결 또는 macOS 받아쓰기 설정을 확인해 주세요."
                status = .error(msg)
                return
            }

            self.recognizer = speechRecognizer
            activeRecognizerName = "SFSpeechRecognizer"
            NSLog("[CallSpeak] Live captions using SFSpeechRecognizer (onDevice=%@)", speechRecognizer.supportsOnDeviceRecognition ? "yes" : "no")
        }

        // Start audio capture according to selected source
        do {
            switch source {
            case .systemAudio:
                try await capturer.startSystemAudioCapture()
            case .inputDevice:
                guard let dev = inputDevice else {
                    let msg = appLanguage == .english
                        ? "No audio input device selected for captions."
                        : "자막 인식에 사용할 오디오 입력 장치가 선택되지 않았습니다."
                    teardownAnalyzerBackend()
                    status = .error(msg)
                    return
                }
                let micAuth = await ensureMicrophoneAuthorization()
                guard requestID == startRequestID else { return }
                guard micAuth else {
                    teardownAnalyzerBackend()
                    let msg = appLanguage == .english
                        ? "Microphone permission required for input device capture."
                        : "입력 장치 캡처를 위해 마이크 권한이 필요합니다."
                    status = .permissionRequired(msg)
                    return
                }
                try capturer.startInputDeviceCapture(deviceID: dev.deviceID, deviceName: dev.name)
            }
        } catch {
            teardownAnalyzerBackend()
            let errText = error.localizedDescription
            if source == .systemAudio && (errText.lowercased().contains("declined") || errText.lowercased().contains("permission") || errText.contains("권한")) {
                status = .permissionRequired(
                    appLanguage == .english
                        ? "System Audio Recording permission required in System Settings > Privacy & Security > Screen & System Audio Recording."
                        : "시스템 오디오 녹음 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 화면 및 시스템 오디오 녹음에서 CallSpeak을 허용해 주세요."
                )
            } else {
                status = .error(errText)
            }
            return
        }

        guard requestID == startRequestID else {
            // stop()/start() was called while capture was starting.
            capturer.stop()
            return
        }

        isListening = true
        listeningStartedAt = Date()
        hasHeardNonSilentAudio = false
        didEmitSilenceHint = false
        onSilenceHintChanged?(false)

        if !usingAnalyzer {
            startNewRecognitionTask()
        }
        startWatchdogTimer()
        status = .listening
    }

    private func ensureSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { newStatus in
                continuation.resume(returning: newStatus)
            }
        }
    }

    private func ensureMicrophoneAuthorization() async -> Bool {
        let current = AVCaptureDevice.authorizationStatus(for: .audio)
        if current == .authorized { return true }
        if current != .notDetermined { return false }
        return await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    // MARK: - Recognition Task Lifecycle & Seamless Rotation

    private func startNewRecognitionTask() {
        guard isListening, let recognizer else { return }

        teardownRecognitionTask()

        sessionGeneration &+= 1
        let gen = sessionGeneration
        taskStartedAt = Date()
        lastPartialUpdatedAt = nil

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .unspecified
        // Keep addsPunctuation = false so Apple's Speech service streams partial words immediately
        // without buffering 0.5–1.2s waiting to infer trailing punctuation.
        request.addsPunctuation = false
        // Bias toward phrases common in Korean ARS / IVR prompts heard on outgoing calls.
        if currentLanguage == .korean {
            request.contextualStrings = Self.koreanARSPhrases
        }
        // Use on-device automatically whenever supported (Apple Silicon),
        // and fall back cleanly to Apple Speech service on Intel Macs where supportsOnDeviceRecognition == false.
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        _ = audioBridge.setActiveRequest(request)

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, self.isListening, self.sessionGeneration == gen else { return }

                if let result {
                    let text = LiveCaptionTextAccumulator.clean(result.bestTranscription.formattedString)
                    if !text.isEmpty {
                        if text != self.livePartialText {
                            self.livePartialText = text
                            self.lastPartialUpdatedAt = Date()
                        }
                    }

                    if result.isFinal {
                        self.commitCurrentPartialIfNeeded()
                        self.startNewRecognitionTask()
                        return
                    }
                }

                if let error {
                    // Commit whatever partial text we already recognized before rotating.
                    self.commitCurrentPartialIfNeeded()

                    let nsErr = error as NSError
                    // Common benign/recoverable Speech framework errors during continuous listening:
                    // 1110 (no speech detected), 203 (retry), 216 (request cancelled), 301 (recognition cancelled), 1101 (local service reset)
                    let recoverableCodes: Set<Int> = [203, 209, 216, 301, 1101, 1107, 1110]
                    if recoverableCodes.contains(nsErr.code) || nsErr.domain == "kAFAssistantErrorDomain" || nsErr.domain == "kLSRErrorDomain" {
                        // Brief delay before rotating so we never spin tightly on errors.
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 120_000_000)
                            guard let self, self.isListening, self.sessionGeneration == gen else { return }
                            self.startNewRecognitionTask()
                        }
                    } else {
                        self.stop(resetStatus: false)
                        self.status = .error(error.localizedDescription)
                    }
                }
            }
        }
    }

    private static let koreanARSPhrases: [String] = [
        "번을 눌러 주세요", "번을 누르세요", "우물정자", "별표", "샵", "상담원 연결", "상담원",
        "고객센터", "본인 확인", "주민등록번호", "생년월일", "휴대폰 번호", "전화번호", "카드번호",
        "비밀번호", "인증번호", "다시 듣기", "이전 메뉴", "처음으로", "잠시만 기다려 주십시오",
        "연결 중입니다", "통화량이 많아", "지금 거신 번호는", "없는 번호입니다", "전원이 꺼져 있어",
        "삐 소리", "음성사서함", "입력하신", "확인되었습니다", "종료하시려면"
    ]

    // MARK: - SpeechAnalyzer (macOS 26) Backend

    @available(macOS 26.0, *)
    private func startAnalyzerBackend(language: CaptionLanguage, requestID: UInt64) async -> Bool {
        let backend = AnalyzerSpeechBackend()
        // Register first so a stop() during the (possibly long) model download tears it down.
        analyzerBackend = backend
        do {
            let started = try await backend.start(locale: language.locale) { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.handleAnalyzerEvent(event, requestID: requestID)
                }
            }
            guard started, requestID == startRequestID else {
                if analyzerBackend === backend { analyzerBackend = nil }
                backend.stop()
                return false
            }
        } catch {
            NSLog("[CallSpeak] SpeechAnalyzer unavailable, falling back: %@", error.localizedDescription)
            if analyzerBackend === backend { analyzerBackend = nil }
            backend.stop()
            return false
        }

        analyzerFinalizedText = ""
        analyzerVolatileText = ""
        audioBridge.setAnalyzerBackend(backend)
        activeRecognizerName = "SpeechAnalyzer"
        NSLog("[CallSpeak] Live captions using SpeechAnalyzer (on-device %@ model)", language.rawValue)
        return true
    }

    private static func captionEnginePreference() -> String {
        let raw = ProcessInfo.processInfo.environment["CALLSPEAK_CAPTION_ENGINE"]
            ?? UserDefaults.standard.string(forKey: "captionEngine")
            ?? "auto"
        let value = raw.lowercased()
        return ["auto", "apple", "sherpa", "sfspeech"].contains(value) ? value : "auto"
    }

    /// Offline SenseVoice + Silero VAD (sherpa-onnx). Loading the ~230 MB model takes a moment,
    /// so it is done off the main actor.
    private func startSherpaBackend(language: CaptionLanguage, requestID: UInt64) async -> Bool {
        guard SherpaOnnxCaptionBackend.isBundled else { return false }
        let lang = language == .english ? "en" : "ko"
        let handler: @Sendable (CaptionBackendEvent) -> Void = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleAnalyzerEvent(event, requestID: requestID)
            }
        }
        let backend: SherpaOnnxCaptionBackend? = await Task.detached(priority: .userInitiated) {
            SherpaOnnxCaptionBackend(language: lang, onEvent: handler)
        }.value
        guard let backend else { return false }
        guard requestID == startRequestID else {
            backend.stop()
            return false
        }
        analyzerBackend = backend
        analyzerFinalizedText = ""
        analyzerVolatileText = ""
        audioBridge.setAnalyzerBackend(backend)
        activeRecognizerName = "sherpa-onnx SenseVoice"
        NSLog("[CallSpeak] Live captions using offline sherpa-onnx SenseVoice (%@)", lang)
        return true
    }

    private func teardownAnalyzerBackend() {
        audioBridge.setAnalyzerBackend(nil)
        analyzerBackend?.stop()
        analyzerBackend = nil
        analyzerFinalizedText = ""
        analyzerVolatileText = ""
    }

    private func handleAnalyzerEvent(_ event: CaptionBackendEvent, requestID: UInt64) {
        guard requestID == startRequestID, usingAnalyzer else { return }

        switch event {
        case .volatile(let raw):
            analyzerVolatileText = LiveCaptionTextAccumulator.clean(raw)
        case .final(let raw):
            let text = LiveCaptionTextAccumulator.clean(raw)
            if !text.isEmpty {
                analyzerFinalizedText = analyzerFinalizedText.isEmpty ? text : analyzerFinalizedText + " " + text
            }
            analyzerVolatileText = ""
        case .failed(let message):
            stop(resetStatus: false)
            status = .error(message)
            return
        }

        refreshAnalyzerPartial()

        if analyzerFinalizedText.count >= analyzerMaxPendingCharacters {
            commitAnalyzerFinalizedText()
        }
    }

    private func refreshAnalyzerPartial() {
        let combined = LiveCaptionTextAccumulator.clean(analyzerFinalizedText + " " + analyzerVolatileText)
        if combined != livePartialText {
            livePartialText = combined
            lastPartialUpdatedAt = combined.isEmpty ? nil : Date()
        }
    }

    /// Commits only finalized analyzer text, keeping the in-progress volatile text on screen,
    /// so a phrase is never logged twice when its volatile result later becomes final.
    private func commitAnalyzerFinalizedText() {
        let candidate = LiveCaptionTextAccumulator.clean(analyzerFinalizedText)
        analyzerFinalizedText = ""
        let remaining = LiveCaptionTextAccumulator.clean(analyzerVolatileText)
        livePartialText = remaining
        lastPartialUpdatedAt = remaining.isEmpty ? nil : Date()
        commitCandidate(candidate)
    }

    private func teardownRecognitionTask() {
        let oldRequest = audioBridge.setActiveRequest(nil)
        oldRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    private func commitCurrentPartialIfNeeded() {
        let candidate = LiveCaptionTextAccumulator.clean(livePartialText)
        livePartialText = ""
        lastPartialUpdatedAt = nil
        analyzerFinalizedText = ""
        analyzerVolatileText = ""
        commitCandidate(candidate)
    }

    private func commitCandidate(_ candidate: String) {
        let elapsed = Date().timeIntervalSince(lastCommittedAt)
        guard LiveCaptionTextAccumulator.shouldCommit(
            candidate: candidate,
            lastCommitted: lastCommittedText,
            elapsedSinceLastCommit: elapsed
        ) else {
            return
        }

        lastCommittedText = candidate
        lastCommittedAt = Date()
        onFinalUtterance?(candidate)
    }

    private func startWatchdogTimer() {
        watchdogTimer?.invalidate()
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleWatchdogTick()
            }
        }
    }

    private func handleWatchdogTick() {
        guard isListening else { return }
        let now = Date()

        // 1. If we've been capturing system audio for >6 seconds with complete digital silence,
        //    surface a gentle non-blocking permission hint (Core Audio Process Tap can return silence if TCC denied).
        if currentSource == .systemAudio && !hasHeardNonSilentAudio && !didEmitSilenceHint {
            if now.timeIntervalSince(listeningStartedAt) >= 6.0 {
                didEmitSilenceHint = true
                onSilenceHintChanged?(true)
            }
        }

        // SpeechAnalyzer keeps one continuous session: no task rotation, and only finalized text is committed.
        if usingAnalyzer {
            if let lastUpdate = lastPartialUpdatedAt,
               !analyzerFinalizedText.isEmpty,
               analyzerVolatileText.isEmpty,
               now.timeIntervalSince(lastUpdate) >= utterancePauseSeconds {
                commitAnalyzerFinalizedText()
            }
            return
        }

        // 2. Finalize utterance after brief speaker pause so conversation stays cleanly segmented.
        if let lastUpdate = lastPartialUpdatedAt,
           !livePartialText.isEmpty,
           now.timeIntervalSince(lastUpdate) >= utterancePauseSeconds {
            commitCurrentPartialIfNeeded()
            startNewRecognitionTask()
            return
        }

        // 3. Rotate recognition task proactively before Apple's ~60s limit.
        if now.timeIntervalSince(taskStartedAt) >= maxTaskDurationSeconds {
            commitCurrentPartialIfNeeded()
            startNewRecognitionTask()
        }
    }

}
