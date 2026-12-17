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
    private var lastLevelEmitTime: CFAbsoluteTime = 0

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
        lock.unlock()
    }

    func append(buffer: AVAudioPCMBuffer) {
        lock.lock()
        let request = activeRequest
        lock.unlock()

        if let request, let prepared = IncomingAudioCapturer.prepareFastSpeechBuffer(buffer), prepared.frameLength > 0 {
            request.append(prepared)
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

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.startAsync(language: language, source: source, inputDevice: inputDevice)
        }
    }

    public func stop(resetStatus: Bool = true) {
        if !livePartialText.isEmpty {
            commitCurrentPartialIfNeeded()
        }

        isListening = false
        sessionGeneration &+= 1
        watchdogTimer?.invalidate()
        watchdogTimer = nil

        capturer.stop()
        teardownRecognitionTask()
        audioBridge.resetConverter()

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
        inputDevice: AudioDeviceInfo?
    ) async {
        let auth = await ensureSpeechAuthorization()
        speechAuthorizationStatus = auth
        guard auth == .authorized else {
            let msg = appLanguage == .english
                ? "Speech Recognition permission required. Allow CallSpeak in System Settings > Privacy & Security > Speech Recognition."
                : "음성 인식 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 음성 인식에서 CallSpeak을 허용해 주세요."
            status = .permissionRequired(msg)
            return
        }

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
                    status = .error(msg)
                    return
                }
                let micAuth = await ensureMicrophoneAuthorization()
                guard micAuth else {
                    let msg = appLanguage == .english
                        ? "Microphone permission required for input device capture."
                        : "입력 장치 캡처를 위해 마이크 권한이 필요합니다."
                    status = .permissionRequired(msg)
                    return
                }
                try capturer.startInputDeviceCapture(deviceID: dev.deviceID, deviceName: dev.name)
            }
        } catch {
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

        isListening = true
        listeningStartedAt = Date()
        hasHeardNonSilentAudio = false
        didEmitSilenceHint = false
        onSilenceHintChanged?(false)

        startNewRecognitionTask()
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

    private func teardownRecognitionTask() {
        let oldRequest = audioBridge.setActiveRequest(nil)
        oldRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    private func commitCurrentPartialIfNeeded() {
        let candidate = LiveCaptionTextAccumulator.clean(livePartialText)
        let elapsed = Date().timeIntervalSince(lastCommittedAt)
        livePartialText = ""
        lastPartialUpdatedAt = nil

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
