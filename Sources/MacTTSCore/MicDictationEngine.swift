import AVFoundation
import CoreAudio
import Foundation
import Speech

/// Pure helper that joins pre-existing editor text, finalized dictation segments, and live partial speech
/// with clean natural spacing.
public enum MicDictationComposer {
    public static func compose(base: String, committedSegments: [String], livePartial: String) -> String {
        let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedSegments = committedSegments
            .map { LiveCaptionTextAccumulator.clean($0) }
            .filter { !$0.isEmpty }
        let cleanedPartial = LiveCaptionTextAccumulator.clean(livePartial)

        var spokenParts = cleanedSegments
        if !cleanedPartial.isEmpty {
            spokenParts.append(cleanedPartial)
        }
        let spokenCombined = spokenParts.joined(separator: " ")

        if trimmedBase.isEmpty {
            return spokenCombined
        }
        if spokenCombined.isEmpty {
            return base
        }

        let needsSpace = !(base.hasSuffix(" ") || base.hasSuffix("\n") || base.hasSuffix("\t"))
        return needsSpace ? "\(base) \(spokenCombined)" : "\(base)\(spokenCombined)"
    }
}

/// Thread-safe audio bridge for streaming physical microphone buffers into SFSpeechAudioBufferRecognitionRequest.
private final class DictationAudioBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var activeRequest: SFSpeechAudioBufferRecognitionRequest?
    private var lastLevelEmitTime: CFAbsoluteTime = 0

    func setActiveRequest(_ request: SFSpeechAudioBufferRecognitionRequest?) -> SFSpeechAudioBufferRecognitionRequest? {
        lock.lock()
        let prev = activeRequest
        activeRequest = request
        lock.unlock()
        return prev
    }

    func resetConverter() {
        lock.lock()
        lastLevelEmitTime = 0
        lock.unlock()
    }

    func append(buffer: AVAudioPCMBuffer) {
        lock.lock()
        let req = activeRequest
        lock.unlock()

        if let req, let prepared = IncomingAudioCapturer.prepareFastSpeechBuffer(buffer), prepared.frameLength > 0 {
            req.append(prepared)
        }
    }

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

/// Real-time MacBook microphone dictation engine that streams the user's spoken voice
/// directly into the composer text field (`inputText`).
@MainActor
public final class MicDictationEngine {
    public var onStatusChanged: ((MicDictationStatus) -> Void)?
    public var onComposedTextChanged: ((String) -> Void)?
    public var onAudioLevelChanged: ((Float) -> Void)?

    public private(set) var status: MicDictationStatus = .idle {
        didSet {
            if status != oldValue {
                onStatusChanged?(status)
            }
        }
    }

    private let capturer = IncomingAudioCapturer()
    private let audioBridge = DictationAudioBridge()

    private var recognizer: SFSpeechRecognizer?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var isDictating = false
    private var sessionGeneration: UInt64 = 0
    private var taskStartedAt = Date()
    private var watchdogTimer: Timer?

    private var baseText: String = ""
    private var committedSegments: [String] = []
    private var currentPartial: String = ""
    private var appLanguage: AppLanguage = .korean

    private let maxTaskDurationSeconds: TimeInterval = 48.0

    public init() {
        let bridge = self.audioBridge
        capturer.onAudioBuffer = { [weak self] buffer, level in
            bridge.append(buffer: buffer)
            guard bridge.shouldEmitLevelNow() else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isDictating else { return }
                self.onAudioLevelChanged?(level)
            }
        }
        capturer.onCaptureStoppedWithError = { [weak self] detail in
            Task { @MainActor [weak self] in
                guard let self, self.isDictating else { return }
                self.stop(resetStatus: false)
                self.status = .error(detail)
            }
        }
    }

    public func start(
        existingText: String,
        language: CaptionLanguage,
        microphoneDevice: AudioDeviceInfo?,
        appLanguage: AppLanguage
    ) {
        stop(resetStatus: false)
        self.baseText = existingText
        self.committedSegments = []
        self.currentPartial = ""
        self.appLanguage = appLanguage
        self.status = .starting

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.startAsync(language: language, microphoneDevice: microphoneDevice)
        }
    }

    public func resetBaseText(_ newBase: String) {
        baseText = newBase
        committedSegments = []
        currentPartial = ""
    }

    public func stop(resetStatus: Bool = true) {
        if !currentPartial.isEmpty {
            let cleaned = LiveCaptionTextAccumulator.clean(currentPartial)
            if !cleaned.isEmpty {
                committedSegments.append(cleaned)
                emitComposedText()
            }
            currentPartial = ""
        }

        isDictating = false
        sessionGeneration &+= 1
        watchdogTimer?.invalidate()
        watchdogTimer = nil

        capturer.stop()
        teardownRecognitionTask()
        audioBridge.resetConverter()
        onAudioLevelChanged?(0)

        if resetStatus {
            status = .idle
        }
    }

    // MARK: - Internal Startup

    private func startAsync(language: CaptionLanguage, microphoneDevice: AudioDeviceInfo?) async {
        // 1. Microphone permission
        let micGranted = await ensureMicrophonePermission()
        guard micGranted else {
            let msg = appLanguage == .english
                ? "Microphone permission required. Allow CallSpeak in System Settings > Privacy & Security > Microphone."
                : "마이크 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 마이크에서 CallSpeak을 허용해 주세요."
            status = .permissionRequired(msg)
            return
        }

        // 2. Speech recognition permission
        let speechAuth = await ensureSpeechAuthorization()
        guard speechAuth == .authorized else {
            let msg = appLanguage == .english
                ? "Speech Recognition permission required. Allow CallSpeak in System Settings > Privacy & Security > Speech Recognition."
                : "음성 인식 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 음성 인식에서 CallSpeak을 허용해 주세요."
            status = .permissionRequired(msg)
            return
        }

        guard let mic = microphoneDevice else {
            let msg = appLanguage == .english
                ? "No physical microphone detected on this Mac."
                : "사용 가능한 맥북 마이크를 찾을 수 없습니다."
            status = .error(msg)
            return
        }

        guard let speechRecognizer = SFSpeechRecognizer(locale: language.locale),
              speechRecognizer.isAvailable else {
            let msg = appLanguage == .english
                ? "Speech recognition service is currently unavailable."
                : "음성 인식 서비스를 현재 사용할 수 없습니다. 네트워크 또는 받아쓰기 설정을 확인해 주세요."
            status = .error(msg)
            return
        }

        self.recognizer = speechRecognizer

        do {
            try capturer.startInputDeviceCapture(deviceID: mic.deviceID, deviceName: mic.name)
        } catch {
            status = .error(error.localizedDescription)
            return
        }

        isDictating = true
        startNewRecognitionTask()
        startWatchdogTimer()
        status = .listening
    }

    private func ensureMicrophonePermission() async -> Bool {
        let current = AVCaptureDevice.authorizationStatus(for: .audio)
        if current == .authorized { return true }
        if current != .notDetermined { return false }
        return await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private func ensureSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined { return current }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { newStatus in
                continuation.resume(returning: newStatus)
            }
        }
    }

    // MARK: - Recognition Lifecycle

    private func startNewRecognitionTask() {
        guard isDictating, let recognizer else { return }

        teardownRecognitionTask()
        sessionGeneration &+= 1
        let gen = sessionGeneration
        taskStartedAt = Date()
        currentPartial = ""

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .unspecified
        request.addsPunctuation = false
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        _ = audioBridge.setActiveRequest(request)

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self, self.isDictating, self.sessionGeneration == gen else { return }

                if let result {
                    let cleaned = LiveCaptionTextAccumulator.clean(result.bestTranscription.formattedString)
                    if !cleaned.isEmpty {
                        self.currentPartial = cleaned
                        self.emitComposedText()
                    }
                    if result.isFinal {
                        self.commitCurrentPartial()
                        self.startNewRecognitionTask()
                        return
                    }
                }

                if let error {
                    self.commitCurrentPartial()
                    let nsErr = error as NSError
                    let recoverableCodes: Set<Int> = [203, 209, 216, 301, 1101, 1107, 1110]
                    if recoverableCodes.contains(nsErr.code) || nsErr.domain == "kAFAssistantErrorDomain" || nsErr.domain == "kLSRErrorDomain" {
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 120_000_000)
                            guard let self, self.isDictating, self.sessionGeneration == gen else { return }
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
        let oldReq = audioBridge.setActiveRequest(nil)
        oldReq?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    private func commitCurrentPartial() {
        let cleaned = LiveCaptionTextAccumulator.clean(currentPartial)
        currentPartial = ""
        guard !cleaned.isEmpty else { return }
        committedSegments.append(cleaned)
        emitComposedText()
    }

    private func emitComposedText() {
        let composed = MicDictationComposer.compose(
            base: baseText,
            committedSegments: committedSegments,
            livePartial: currentPartial
        )
        onComposedTextChanged?(composed)
    }

    private func startWatchdogTimer() {
        watchdogTimer?.invalidate()
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isDictating else { return }
                if Date().timeIntervalSince(self.taskStartedAt) >= self.maxTaskDurationSeconds {
                    self.commitCurrentPartial()
                    self.startNewRecognitionTask()
                }
            }
        }
    }
}
