import AVFoundation
import Combine
import Foundation
import Speech

@MainActor
public final class TTSCoordinator: ObservableObject {
    // MARK: - Input (never persisted to disk for privacy)
    @Published public var inputText: String = ""

    // MARK: - Playback & Metering State
    @Published public private(set) var status: PlaybackStatus = .idle
    @Published public private(set) var queue: [QueueItem] = []
    @Published public private(set) var activeItem: QueueItem?
    /// In-memory-only transcript of spoken utterances for the current session.
    /// Never persisted automatically; only written when the user explicitly exports/saves.
    @Published public private(set) var sessionTranscript: [CallTranscriptEntry] = []
    /// Archived completed calls (1 call = 1 page, in-memory only until saved).
    @Published public private(set) var completedCalls: [CallSessionRecord] = []
    @Published public private(set) var currentCallStartedAt: Date = Date()
    @Published public private(set) var currentCallTitle: String?
    @Published public private(set) var ttsLevel: Float = 0
    @Published public private(set) var micLevel: Float = 0
    @Published public private(set) var isMicBridgeRunning: Bool = false
    @Published public private(set) var microphonePermission: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)

    // MARK: - Real-Time Incoming Call Captions (STT)
    @Published public private(set) var captionStatus: LiveCaptionStatus = .idle
    @Published public private(set) var liveCaptionText: String = ""
    @Published public private(set) var incomingAudioLevel: Float = 0
    @Published public private(set) var showCaptionSilenceHint: Bool = false
    @Published public private(set) var speechPermission: SFSpeechRecognizerAuthorizationStatus = SFSpeechRecognizer.authorizationStatus()
    @Published public private(set) var systemAudioSetupState: SystemAudioSetupState = .notChecked

    // MARK: - MacBook Microphone Voice-to-Text Dictation (into inputText)
    @Published public private(set) var dictationStatus: MicDictationStatus = .idle
    @Published public private(set) var dictationLevel: Float = 0

    // MARK: - Smart Auto-Switch (Idle MacBook Mic→Text ↔ Active Call Live Captions)
    @Published public private(set) var detectedActiveCall: DetectedCallInfo?
    @Published public private(set) var autoSwitchState: AutoSwitchState = .off

    // MARK: - Voices
    @Published public private(set) var allInstalledVoices: [VoiceInfo] = []
    @Published public private(set) var koreanVoiceAvailability: KoreanVoiceAvailability = .missing

    // MARK: - Audio Devices & Feedback Guard
    @Published public private(set) var audioDevices: [AudioDeviceInfo] = []
    @Published public private(set) var feedbackGuard: FeedbackGuardResult = .clear

    // MARK: - Persisted Settings & User-Saved Quick Phrases
    @Published public var settings: AppSettings {
        didSet {
            settingsStore.saveSettings(settings)
            handleSettingsUpdated(previous: oldValue)
        }
    }

    @Published public private(set) var quickPhrases: [QuickPhrase] = []

    // MARK: - Services
    private let voiceCatalog: VoiceCatalog
    private let deviceManager: AudioDeviceManager
    private let router: AudioOutputRouter
    private let synthesisEngine: SpeechSynthesisEngine
    private let liveCaptionEngine: LiveCaptionEngine
    private let micDictationEngine: MicDictationEngine
    private let callActivityMonitor: CallActivityMonitor
    private let settingsStore: SettingsStore

    private var activeRoutingDeviceUIDs: Set<String> = []
    private var isShuttingDown = false
    private var isAutoSwitchActivated = false
    private var preCallOutputMode: OutputMode?
    private var autoStartedCaptionsForCall = false
    private var resumeAutoDictationAfterTTS = false

    public init(
        settingsStore: SettingsStore = SettingsStore(),
        voiceCatalog: VoiceCatalog = VoiceCatalog(),
        deviceManager: AudioDeviceManager = AudioDeviceManager(),
        router: AudioOutputRouter = AudioOutputRouter()
    ) {
        self.settingsStore = settingsStore
        self.voiceCatalog = voiceCatalog
        self.deviceManager = deviceManager
        self.router = router
        self.synthesisEngine = SpeechSynthesisEngine(router: router, voiceCatalog: voiceCatalog)
        self.liveCaptionEngine = LiveCaptionEngine()
        self.micDictationEngine = MicDictationEngine()
        self.callActivityMonitor = CallActivityMonitor()
        self.settings = settingsStore.loadSettings()
        self.quickPhrases = settingsStore.loadQuickPhrases()
        if self.settings.hasVerifiedSystemAudioPermission {
            self.systemAudioSetupState = .ready
        }

        wireCallbacks()
        refreshVoices()
        refreshAudioDevices(isSystemTopologyEvent: false)
        deviceManager.startMonitoring()
    }

    // MARK: - Computed Properties

    public var filteredVoices: [VoiceInfo] {
        allInstalledVoices.filter { voice in
            switch settings.voiceFilter {
            case .koreanAndEnglish: return voice.isKorean || voice.isEnglish
            case .koreanOnly: return voice.isKorean
            case .englishOnly: return voice.isEnglish
            }
        }
    }

    public var outputDevices: [AudioDeviceInfo] {
        audioDevices.filter(\.canOutput)
    }

    public var virtualOutputDevices: [AudioDeviceInfo] {
        audioDevices.filter { $0.isVirtual && $0.canOutput }
    }

    public var physicalOutputDevices: [AudioDeviceInfo] {
        audioDevices.filter { !$0.isVirtual && $0.canOutput }
    }

    public var physicalInputDevices: [AudioDeviceInfo] {
        audioDevices.filter { !$0.isVirtual && $0.canInput }
    }

    public var allInputDevices: [AudioDeviceInfo] {
        audioDevices.filter(\.canInput)
    }

    public var selectedCaptionInputDevice: AudioDeviceInfo? {
        if let uid = settings.selectedCaptionInputUID,
           let match = allInputDevices.first(where: { $0.uid == uid }) {
            return match
        }
        return physicalInputDevices.first(where: \.isDefaultInput)
            ?? physicalInputDevices.first
            ?? allInputDevices.first
    }

    public var recentRemoteCaptions: [CallTranscriptEntry] {
        Array(sessionTranscript.filter { $0.speaker == .remote }.suffix(4))
    }

    public var hasVirtualAudioDevice: Bool {
        !virtualOutputDevices.isEmpty
    }

    public var selectedVirtualDevice: AudioDeviceInfo? {
        if let uid = settings.selectedVirtualDeviceUID,
           let match = outputDevices.first(where: { $0.uid == uid }) {
            return match
        }
        return virtualOutputDevices.first
    }

    public var selectedMonitorDevice: AudioDeviceInfo? {
        if let uid = settings.selectedMonitorDeviceUID,
           let match = outputDevices.first(where: { $0.uid == uid }) {
            return match
        }
        return physicalOutputDevices.first(where: \.isDefaultOutput)
            ?? physicalOutputDevices.first
            ?? outputDevices.first
    }

    public var selectedMicrophoneDevice: AudioDeviceInfo? {
        if let uid = settings.selectedMicDeviceUID,
           let match = physicalInputDevices.first(where: { $0.uid == uid }) {
            return match
        }
        return physicalInputDevices.first(where: \.isDefaultInput)
            ?? physicalInputDevices.first
    }

    public var connectionStatusTitle: String {
        let en = (settings.appLanguage == .english)
        switch settings.outputMode {
        case .localPreview:
            if let dev = selectedMonitorDevice {
                return en ? "Local Preview Ready · \(dev.name)" : "로컬 미리 듣기 준비됨 · \(dev.name)"
            }
            return en ? "No Output Device" : "출력 장치 없음"
        case .callTTSOnly:
            if let dev = selectedVirtualDevice {
                if dev.isBidirectionalVirtual {
                    return en ? "Call Output Ready (TTS Only) · \(dev.name)" : "통화 전달 준비됨 (TTS 전용) · \(dev.name)"
                }
                return en ? "Check Virtual Device · \(dev.name)" : "가상 장치 확인 필요 · \(dev.name)"
            }
            return en ? "No Virtual Audio Device (BlackHole 2ch needed)" : "가상 오디오 장치 미설치 (BlackHole 2ch 필요)"
        case .callMixedWithMic:
            if let vDev = selectedVirtualDevice, let mic = selectedMicrophoneDevice {
                if isMicBridgeRunning {
                    return en ? "Call Mix Active · \(mic.name) + TTS → \(vDev.name)" : "통화 혼합 활성 · \(mic.name) + TTS → \(vDev.name)"
                }
                return en ? "Call Mix Standby · \(mic.name) + TTS → \(vDev.name)" : "통화 혼합 대기 · \(mic.name) + TTS → \(vDev.name)"
            }
            return en ? "Check Virtual Device or Mic" : "가상 장치 또는 실제 마이크 확인 필요"
        }
    }

    // MARK: - Refresh Voices & Devices

    public func refreshVoices() {
        let voices = voiceCatalog.installedKoreanAndEnglishVoices(includeNovelty: settings.showNoveltyVoices)
        allInstalledVoices = voices
        koreanVoiceAvailability = voiceCatalog.koreanAvailability(from: voices)

        if let selected = settings.selectedVoiceIdentifier,
           voices.contains(where: { $0.id == selected }) {
            return
        }
        if settings.appLanguage == .english,
           let preferredEn = voices.first(where: { $0.language == "en-US" && !$0.isNovelty })
            ?? voices.first(where: { $0.isEnglish && !$0.isNovelty }) {
            settings.selectedVoiceIdentifier = preferredEn.id
            return
        }
        if let preferred = voiceCatalog.preferredDefaultVoice(from: voices) {
            settings.selectedVoiceIdentifier = preferred.id
        }
    }

    public func refreshAudioDevices(isSystemTopologyEvent: Bool = false) {
        let updated = deviceManager.fetchDevices()
        let updatedUIDs = Set(updated.map(\.uid))

        // Safety: if playback or mic bridge was active and any active device disappeared or topology changed,
        // stop safely so we never crash or leak audio to an unexpected output.
        if isSystemTopologyEvent && (status.isActive || isMicBridgeRunning) {
            let lostActiveDevice = !activeRoutingDeviceUIDs.isSubset(of: updatedUIDs)
            if lostActiveDevice || activeRoutingDeviceUIDs.isEmpty {
                stopAllImmediately(clearQueue: false)
                status = .deviceInterrupted("오디오 장치 연결이 해제되거나 변경되어 재생을 안전하게 중단했습니다.")
            } else {
                // Even if devices remain, default device might have changed. Re-check FeedbackGuard.
                audioDevices = updated
                recomputeFeedbackGuard()
                if feedbackGuard.isBlocked {
                    stopAllImmediately(clearQueue: false)
                    status = .deviceInterrupted(feedbackGuard.blockingReason ?? "오디오 구성 변경으로 재생을 중단했습니다.")
                }
                return
            }
        }

        audioDevices = updated

        // Keep sensible default selections when current UID is missing.
        if settings.selectedVirtualDeviceUID == nil || !updatedUIDs.contains(settings.selectedVirtualDeviceUID ?? "") {
            settings.selectedVirtualDeviceUID = virtualOutputDevices.first?.uid
        }
        if settings.selectedMonitorDeviceUID == nil || !updatedUIDs.contains(settings.selectedMonitorDeviceUID ?? "") {
            settings.selectedMonitorDeviceUID = (physicalOutputDevices.first(where: \.isDefaultOutput) ?? physicalOutputDevices.first)?.uid
        }
        if settings.selectedMicDeviceUID == nil || !physicalInputDevices.contains(where: { $0.uid == settings.selectedMicDeviceUID }) {
            settings.selectedMicDeviceUID = (physicalInputDevices.first(where: \.isDefaultInput) ?? physicalInputDevices.first)?.uid
        }

        recomputeFeedbackGuard()
    }

    public func recomputeFeedbackGuard() {
        feedbackGuard = FeedbackGuard.validate(
            mode: settings.outputMode,
            virtualOutputDevice: selectedVirtualDevice,
            monitorDevice: selectedMonitorDevice,
            microphoneDevice: selectedMicrophoneDevice,
            enableMonitoring: settings.enableMonitoring,
            language: settings.appLanguage
        )
    }

    // MARK: - Microphone Permission & Live Mic Bridge

    public func requestMicrophonePermissionIfNeeded() {
        let current = AVCaptureDevice.authorizationStatus(for: .audio)
        microphonePermission = current
        guard current == .notDetermined else { return }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.microphonePermission = granted ? .authorized : .denied
                if granted && self.settings.outputMode == .callMixedWithMic {
                    self.startMicBridgeIfConfigured()
                }
                self.evaluateAutoSwitchState()
            }
        }
    }

    public func toggleMicBridge() {
        if isMicBridgeRunning {
            stopAllImmediately(clearQueue: false)
        } else {
            startMicBridgeIfConfigured()
        }
    }

    public func startMicBridgeIfConfigured() {
        guard settings.outputMode == .callMixedWithMic else { return }
        recomputeFeedbackGuard()
        if feedbackGuard.isBlocked {
            status = .error(feedbackGuard.blockingReason ?? "오디오 설정을 확인하세요.")
            return
        }
        let perm = AVCaptureDevice.authorizationStatus(for: .audio)
        microphonePermission = perm
        if perm == .notDetermined {
            requestMicrophonePermissionIfNeeded()
            return
        }
        if perm == .denied || perm == .restricted {
            status = .error("마이크 권한이 거부되어 있습니다. 시스템 설정 > 개인정보 보호 및 보안 > 마이크에서 권한을 허용하세요.")
            return
        }

        do {
            try configureRouter(for: .callMixedWithMic)
            isMicBridgeRunning = true
        } catch {
            isMicBridgeRunning = false
            status = .error(error.localizedDescription)
        }
    }

    // MARK: - Playback & Queue Controls

    /// Speaks immediately using the current selected output mode.
    /// Stops any active utterance first so voices NEVER overlap.
    public func speakInputImmediately() {
        speakTextImmediately(inputText, modeOverride: nil)
    }

    /// Always plays locally on the user's speaker/headphones without touching the call virtual mic.
    public func previewInputLocally() {
        speakTextImmediately(inputText, modeOverride: .localPreview)
    }

    public func speakTextImmediately(_ rawText: String, modeOverride: OutputMode? = nil) {
        if dictationStatus.isActive {
            resumeAutoDictationAfterTTS = settings.autoSwitchEnabled && detectedActiveCall == nil
            stopMicDictation()
        }
        let trimmed = TextChunker.normalize(rawText)
        guard !trimmed.isEmpty else {
            status = .error("읽을 문장을 입력하거나 붙여 넣어 주세요.")
            return
        }

        let targetMode = modeOverride ?? settings.outputMode
        let item = QueueItem(
            text: trimmed,
            voiceIdentifier: settings.selectedVoiceIdentifier,
            rate: settings.rate,
            volume: settings.ttsVolume,
            outputMode: targetMode
        )

        // Immediately interrupt current utterance to guarantee zero overlap.
        synthesisEngine.stopPlayback(keepMicBridgeActive: targetMode == .callMixedWithMic && isMicBridgeRunning)
        activeItem = nil
        startPlaying(item: item)
    }

    public func enqueueInput() {
        enqueueText(inputText, modeOverride: nil)
    }

    public func enqueueText(_ rawText: String, modeOverride: OutputMode? = nil) {
        let trimmed = TextChunker.normalize(rawText)
        guard !trimmed.isEmpty else {
            status = .error("대기열에 추가할 문장을 입력해 주세요.")
            return
        }

        let targetMode = modeOverride ?? settings.outputMode
        let item = QueueItem(
            text: trimmed,
            voiceIdentifier: settings.selectedVoiceIdentifier,
            rate: settings.rate,
            volume: settings.ttsVolume,
            outputMode: targetMode
        )

        if activeItem == nil && !status.isActive {
            startPlaying(item: item)
        } else {
            queue.append(item)
        }
    }

    public func pausePlayback() {
        guard status.isSpeaking else { return }
        synthesisEngine.pause()
        status = .paused(preview: activeItem?.shortPreview ?? "")
    }

    public func resumePlayback() {
        guard status.isPaused else { return }
        synthesisEngine.resume()
        status = .speaking(preview: activeItem?.shortPreview ?? "", chunkIndex: 1, totalChunks: 1)
    }

    public func togglePauseResume() {
        if status.isSpeaking {
            pausePlayback()
        } else if status.isPaused {
            resumePlayback()
        }
    }

    public func stopSpeakingKeepQueue() {
        synthesisEngine.stopPlayback(keepMicBridgeActive: settings.outputMode == .callMixedWithMic && isMicBridgeRunning)
        activeItem = nil
        status = .idle
        scheduleAutoDictationResumeIfNeeded()
    }

    /// Cancels current playback AND removes all pending items in the queue immediately.
    public func cancelAllAndClearQueue() {
        queue.removeAll()
        synthesisEngine.stopPlayback(keepMicBridgeActive: settings.outputMode == .callMixedWithMic && isMicBridgeRunning)
        activeItem = nil
        status = .idle
        scheduleAutoDictationResumeIfNeeded()
    }

    public func removeQueueItem(_ id: UUID) {
        queue.removeAll { $0.id == id }
    }

    public func clearSessionTranscript() {
        sessionTranscript.removeAll()
        currentCallStartedAt = Date()
        currentCallTitle = nil
    }

    public func clearAllCallSessions() {
        sessionTranscript.removeAll()
        completedCalls.removeAll()
        currentCallStartedAt = Date()
        currentCallTitle = nil
    }

    /// Archives the current non-empty call as its own 1-page record and begins a fresh call page.
    public func startNewCallSession(title: String? = nil) {
        if !sessionTranscript.isEmpty {
            let nextNumber = completedCalls.count + 1
            let resolvedTitle = currentCallTitle
                ?? (settings.appLanguage == .english ? "Call #\(nextNumber)" : "통화 #\(nextNumber)")
            let record = CallSessionRecord(
                callNumber: nextNumber,
                title: resolvedTitle,
                startedAt: sessionTranscript.first?.timestamp ?? currentCallStartedAt,
                endedAt: sessionTranscript.last?.timestamp ?? Date(),
                entries: sessionTranscript
            )
            completedCalls.append(record)
            sessionTranscript.removeAll()
        }
        currentCallStartedAt = Date()
        currentCallTitle = title
    }

    /// Called when placing a new outgoing call from QuickDialView.
    public func prepareForOutgoingCall() {
        let label = settings.appLanguage == .english ? "iPhone Outgoing Call" : "iPhone 발신 통화"
        if !sessionTranscript.isEmpty {
            startNewCallSession(title: label)
        } else {
            currentCallStartedAt = Date()
            currentCallTitle = label
        }
    }

    public func deleteArchivedCall(_ id: UUID) {
        completedCalls.removeAll { $0.id == id }
    }

    public func currentCallRecord() -> CallSessionRecord {
        let nextNum = completedCalls.count + 1
        let fallbackTitle = settings.appLanguage == .english ? "Current Call #\(nextNum)" : "현재 통화 #\(nextNum)"
        return CallSessionRecord(
            callNumber: nextNum,
            title: currentCallTitle ?? fallbackTitle,
            startedAt: sessionTranscript.first?.timestamp ?? currentCallStartedAt,
            endedAt: sessionTranscript.last?.timestamp ?? Date(),
            entries: sessionTranscript
        )
    }

    public func summaryReport(for record: CallSessionRecord? = nil) -> CallSummaryReport {
        let target = record ?? currentCallRecord()
        return CallSummaryEngine.summarize(
            entries: target.entries,
            callTitle: target.title,
            startedAt: target.startedAt,
            endedAt: target.endedAt,
            lang: settings.appLanguage
        )
    }

    public func formattedOnePageReport(for record: CallSessionRecord? = nil, exportedAt: Date = Date()) -> String {
        let target = record ?? currentCallRecord()
        return CallSummaryEngine.formatOnePagePlainText(
            entries: target.entries,
            callTitle: target.title,
            startedAt: target.startedAt,
            endedAt: target.endedAt,
            exportedAt: exportedAt,
            lang: settings.appLanguage
        )
    }

    public func formattedTranscriptText(exportedAt: Date = Date()) -> String {
        formattedOnePageReport(for: nil, exportedAt: exportedAt)
    }

    public func stopAllImmediately(clearQueue: Bool = true) {
        if clearQueue {
            queue.removeAll()
        }
        synthesisEngine.stopPlayback(keepMicBridgeActive: false)
        router.stopAll()
        isMicBridgeRunning = false
        activeItem = nil
        activeRoutingDeviceUIDs.removeAll()
        status = .idle
    }

    public func shutdownForAppTermination() {
        isShuttingDown = true
        callActivityMonitor.stopMonitoring()
        deviceManager.stopMonitoring()
        liveCaptionEngine.stop()
        micDictationEngine.stop()
        stopAllImmediately(clearQueue: true)
    }

    // MARK: - Smart Auto-Switch (Idle Voice→Text ↔ Incoming/Active Call Mode)

    /// Activates background call detection & automatic mode switching once the app UI is live.
    public func activateAutoSwitchMonitoring() {
        guard !isAutoSwitchActivated else { return }
        isAutoSwitchActivated = true
        callActivityMonitor.startMonitoring()
        evaluateAutoSwitchState()
    }

    public func toggleAutoSwitch() {
        settings.autoSwitchEnabled.toggle()
        if !settings.autoSwitchEnabled {
            resumeAutoDictationAfterTTS = false
            if dictationStatus.isActive {
                stopMicDictation()
            }
            if autoStartedCaptionsForCall {
                stopLiveCaptions()
                autoStartedCaptionsForCall = false
            }
            if let prev = preCallOutputMode {
                settings.outputMode = prev
                preCallOutputMode = nil
            }
            autoSwitchState = .off
        } else {
            evaluateAutoSwitchState()
        }
    }

    public func evaluateAutoSwitchState() {
        guard isAutoSwitchActivated, !isShuttingDown else { return }
        guard settings.autoSwitchEnabled else {
            autoSwitchState = .off
            return
        }

        if let call = detectedActiveCall {
            // Active or incoming call detected: switch to Call TTS + Live Caller Captions
            autoSwitchState = .inCall(appName: call.appName)
            resumeAutoDictationAfterTTS = false

            if dictationStatus.isActive {
                stopMicDictation()
            }

            if hasVirtualAudioDevice && !settings.outputMode.sendsToCall {
                preCallOutputMode = settings.outputMode
                settings.outputMode = .callTTSOnly
            }

            if !captionStatus.isActive && speechPermission == .authorized {
                autoStartedCaptionsForCall = true
                startLiveCaptions()
            }
            return
        }

        // No active call: restore post-call state if we auto-entered call mode
        if autoStartedCaptionsForCall {
            stopLiveCaptions()
            autoStartedCaptionsForCall = false
        }
        if let prev = preCallOutputMode {
            settings.outputMode = prev
            preCallOutputMode = nil
        }

        // Idle mode: automatically listen on MacBook mic to generate text when permissions are granted
        // (skip if the user manually started live caller captions so only one Speech stream runs at a time).
        guard speechPermission == .authorized && microphonePermission == .authorized else {
            autoSwitchState = .waitingForPermissions
            return
        }

        autoSwitchState = .idleDictation
        if !status.isActive && !captionStatus.isActive && !dictationStatus.isActive && selectedMicrophoneDevice != nil {
            startMicDictation()
        }
    }

    internal func handleActiveCallDetected(_ call: DetectedCallInfo?) {
        guard detectedActiveCall != call else { return }
        if let newCall = call {
            // Automatically separate each phone call onto its own 1-page session record.
            let staleGap: TimeInterval = sessionTranscript.last.map { Date().timeIntervalSince($0.timestamp) } ?? 0
            if !sessionTranscript.isEmpty && staleGap >= 20 {
                startNewCallSession(title: newCall.appName)
            } else if currentCallTitle == nil {
                currentCallTitle = newCall.appName
                if sessionTranscript.isEmpty {
                    currentCallStartedAt = Date()
                }
            }
        }
        detectedActiveCall = call
        evaluateAutoSwitchState()
    }

    private func scheduleAutoDictationResumeIfNeeded() {
        guard resumeAutoDictationAfterTTS else { return }
        resumeAutoDictationAfterTTS = false
        guard settings.autoSwitchEnabled, detectedActiveCall == nil else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard let self, !self.isShuttingDown, !self.status.isActive else { return }
            self.evaluateAutoSwitchState()
        }
    }

    // MARK: - MacBook Mic Voice-to-Text Dictation

    public func toggleMicDictation() {
        if dictationStatus.isActive {
            stopMicDictation()
        } else {
            startMicDictation()
        }
    }

    public func startMicDictation() {
        micDictationEngine.start(
            existingText: inputText,
            language: settings.captionLanguage,
            microphoneDevice: selectedMicrophoneDevice,
            appLanguage: settings.appLanguage
        )
    }

    public func stopMicDictation() {
        micDictationEngine.stop()
        dictationLevel = 0
    }

    public func clearInputText() {
        inputText = ""
        if dictationStatus.isActive {
            micDictationEngine.resetBaseText("")
        }
    }

    // MARK: - Live Caller Captioning (Real-Time STT) & Setup Permissions

    public var shouldPresentInitialSetup: Bool {
        !settings.hasCompletedInitialSetup || speechPermission != .authorized
    }

    public func refreshAllPermissions() {
        microphonePermission = AVCaptureDevice.authorizationStatus(for: .audio)
        speechPermission = SFSpeechRecognizer.authorizationStatus()
        liveCaptionEngine.refreshAuthorizationStatus()
        refreshAudioDevices(isSystemTopologyEvent: false)
        evaluateAutoSwitchState()
    }

    public func requestSpeechRecognitionPermission() {
        let current = SFSpeechRecognizer.authorizationStatus()
        speechPermission = current
        guard current == .notDetermined else { return }
        SFSpeechRecognizer.requestAuthorization { [weak self] newStatus in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.speechPermission = newStatus
                self.liveCaptionEngine.refreshAuthorizationStatus()
                self.autoCompleteSetupIfCoreGranted()
                self.evaluateAutoSwitchState()
            }
        }
    }

    public func requestSystemAudioCapturePermission() {
        systemAudioSetupState = .checking
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await IncomingAudioCapturer.probeSystemAudioCapturePermission()
                self.systemAudioSetupState = .ready
                self.settings.hasVerifiedSystemAudioPermission = true
                self.autoCompleteSetupIfCoreGranted()
            } catch {
                self.systemAudioSetupState = .failed(error.localizedDescription)
                self.settings.hasVerifiedSystemAudioPermission = false
            }
        }
    }

    private func autoCompleteSetupIfCoreGranted() {
        if speechPermission == .authorized && systemAudioSetupState.isReady && !settings.hasCompletedInitialSetup {
            settings.hasCompletedInitialSetup = true
        }
    }

    public func completeInitialSetup() {
        settings.hasCompletedInitialSetup = true
    }

    // MARK: - Collapsible UI Section Preferences (Persisted)

    public func isSectionExpanded(_ key: String) -> Bool {
        !settings.collapsedSections.contains(key)
    }

    public func setSectionExpanded(_ key: String, _ expanded: Bool) {
        if expanded {
            settings.collapsedSections.remove(key)
        } else {
            settings.collapsedSections.insert(key)
        }
    }

    public func toggleSection(_ key: String) {
        setSectionExpanded(key, !isSectionExpanded(key))
    }

    public func setSectionsExpanded(_ keys: [String], expanded: Bool) {
        if expanded {
            for k in keys { settings.collapsedSections.remove(k) }
        } else {
            for k in keys { settings.collapsedSections.insert(k) }
        }
    }

    public func toggleLiveCaptions() {
        if captionStatus.isActive {
            stopLiveCaptions()
        } else {
            startLiveCaptions()
        }
    }

    public func startLiveCaptions() {
        // Keep only one Speech recognition stream active at a time so Apple Speech delivers lowest latency.
        if dictationStatus.isActive {
            stopMicDictation()
        }
        liveCaptionEngine.start(
            language: settings.captionLanguage,
            source: settings.captionAudioSource,
            inputDevice: selectedCaptionInputDevice,
            appLanguage: settings.appLanguage
        )
    }

    public func stopLiveCaptions() {
        liveCaptionEngine.stop()
        liveCaptionText = ""
        incomingAudioLevel = 0
        showCaptionSilenceHint = false
        if isAutoSwitchActivated && settings.autoSwitchEnabled && detectedActiveCall == nil {
            evaluateAutoSwitchState()
        }
    }

    // MARK: - Quick Phrases (Stored locally ONLY when explicitly saved by user)

    public func addQuickPhrase(title: String, text: String, shortcutSlot: Int?) {
        let cleanText = TextChunker.normalize(text)
        guard !cleanText.isEmpty else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? String(cleanText.prefix(20)) : cleanTitle

        var updated = quickPhrases
        if let slot = shortcutSlot {
            for idx in updated.indices where updated[idx].shortcutSlot == slot {
                updated[idx].shortcutSlot = nil
            }
        }
        updated.append(QuickPhrase(title: finalTitle, text: cleanText, shortcutSlot: shortcutSlot))
        quickPhrases = updated
        settingsStore.saveQuickPhrases(updated)
    }

    public func updateQuickPhrase(_ phrase: QuickPhrase) {
        var updated = quickPhrases
        if let slot = phrase.shortcutSlot {
            for idx in updated.indices where updated[idx].id != phrase.id && updated[idx].shortcutSlot == slot {
                updated[idx].shortcutSlot = nil
            }
        }
        if let idx = updated.firstIndex(where: { $0.id == phrase.id }) {
            updated[idx] = phrase
            quickPhrases = updated
            settingsStore.saveQuickPhrases(updated)
        }
    }

    public func deleteQuickPhrase(_ id: UUID) {
        quickPhrases.removeAll { $0.id == id }
        settingsStore.saveQuickPhrases(quickPhrases)
    }

    public func triggerQuickPhrase(slot: Int) {
        guard let phrase = quickPhrases.first(where: { $0.shortcutSlot == slot }) else { return }
        speakTextImmediately(phrase.text)
    }

    // MARK: - Internal Playback Helpers

    private func startPlaying(item: QueueItem) {
        let guardResult = FeedbackGuard.validate(
            mode: item.outputMode,
            virtualOutputDevice: selectedVirtualDevice,
            monitorDevice: selectedMonitorDevice,
            microphoneDevice: selectedMicrophoneDevice,
            enableMonitoring: settings.enableMonitoring,
            language: settings.appLanguage
        )
        if item.outputMode == settings.outputMode {
            feedbackGuard = guardResult
        }
        if guardResult.isBlocked {
            activeItem = nil
            status = .error(guardResult.blockingReason ?? "오디오 출력 장치를 확인하세요.")
            return
        }

        if item.outputMode.usesRealMicrophone {
            let perm = AVCaptureDevice.authorizationStatus(for: .audio)
            microphonePermission = perm
            if perm == .notDetermined {
                requestMicrophonePermissionIfNeeded()
                status = .error("마이크 권한 요청을 승인한 뒤 다시 재생해 주세요.")
                return
            }
            if perm == .denied || perm == .restricted {
                status = .error("마이크 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 마이크에서 허용하세요.")
                return
            }
        }

        let chunks = TextChunker.split(item.text)
        guard !chunks.isEmpty else {
            status = .error("읽을 문장이 비어 있습니다.")
            return
        }

        do {
            try configureRouter(for: item.outputMode)
            if item.outputMode == .callMixedWithMic {
                isMicBridgeRunning = true
            }
        } catch {
            activeItem = nil
            status = .error(error.localizedDescription)
            return
        }

        activeItem = item
        sessionTranscript.append(
            CallTranscriptEntry(
                timestamp: Date(),
                text: item.text,
                outputMode: item.outputMode
            )
        )
        status = .preparing
        synthesisEngine.speak(
            chunks: chunks,
            voiceIdentifier: item.voiceIdentifier,
            rate: item.rate,
            keepMicBridgeOnStop: item.outputMode == .callMixedWithMic && isMicBridgeRunning
        )
    }

    private func configureRouter(for mode: OutputMode) throws {
        var usedUIDs = Set<String>()
        if mode.sendsToCall, let v = selectedVirtualDevice {
            usedUIDs.insert(v.uid)
        }
        if (!mode.sendsToCall || settings.enableMonitoring), let m = selectedMonitorDevice {
            usedUIDs.insert(m.uid)
        }
        if mode.usesRealMicrophone, let mic = selectedMicrophoneDevice {
            usedUIDs.insert(mic.uid)
        }
        activeRoutingDeviceUIDs = usedUIDs

        try router.configure(
            mode: mode,
            virtualOutputDevice: selectedVirtualDevice,
            monitorDevice: selectedMonitorDevice,
            microphoneDevice: selectedMicrophoneDevice,
            enableMonitoring: settings.enableMonitoring,
            ttsVolume: settings.ttsVolume,
            micVolume: settings.micVolume
        )
    }

    private func handleSettingsUpdated(previous: AppSettings) {
        router.updateVolumes(ttsVolume: settings.ttsVolume, micVolume: settings.micVolume)

        if previous.showNoveltyVoices != settings.showNoveltyVoices {
            refreshVoices()
        }

        recomputeFeedbackGuard()

        let routingChanged =
            previous.outputMode != settings.outputMode ||
            previous.selectedVirtualDeviceUID != settings.selectedVirtualDeviceUID ||
            previous.selectedMonitorDeviceUID != settings.selectedMonitorDeviceUID ||
            previous.selectedMicDeviceUID != settings.selectedMicDeviceUID ||
            previous.enableMonitoring != settings.enableMonitoring

        if routingChanged {
            if settings.outputMode != .callMixedWithMic && isMicBridgeRunning {
                router.stopAll()
                isMicBridgeRunning = false
            }
            if status.isActive && previous.outputMode != settings.outputMode {
                stopSpeakingKeepQueue()
            }
        }

        let captionConfigChanged =
            previous.captionLanguage != settings.captionLanguage ||
            previous.captionAudioSource != settings.captionAudioSource ||
            previous.selectedCaptionInputUID != settings.selectedCaptionInputUID

        if captionConfigChanged && captionStatus.isActive {
            startLiveCaptions()
        }

        if previous.captionLanguage != settings.captionLanguage && dictationStatus.isActive {
            startMicDictation()
        }

        if previous.autoSwitchEnabled != settings.autoSwitchEnabled {
            evaluateAutoSwitchState()
        }
    }

    private func wireCallbacks() {
        deviceManager.onTopologyChanged = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }
                self.refreshAudioDevices(isSystemTopologyEvent: true)
            }
        }

        router.onTTSLevelChanged = { [weak self] level in
            Task { @MainActor [weak self] in
                self?.ttsLevel = level
            }
        }

        router.onMicLevelChanged = { [weak self] level in
            Task { @MainActor [weak self] in
                self?.micLevel = level
            }
        }

        synthesisEngine.onChunkStarted = { [weak self] index, total, text in
            guard let self else { return }
            let preview = text.count <= 42 ? text : String(text.prefix(42)) + "…"
            self.status = .speaking(preview: preview, chunkIndex: index, totalChunks: total)
        }

        synthesisEngine.onAllChunksCompleted = { [weak self] in
            guard let self else { return }
            self.activeItem = nil
            if !self.queue.isEmpty {
                let next = self.queue.removeFirst()
                self.startPlaying(item: next)
            } else {
                self.status = .completed
                self.scheduleAutoDictationResumeIfNeeded()
            }
        }

        synthesisEngine.onError = { [weak self] message in
            guard let self else { return }
            self.activeItem = nil
            self.status = .error(message)
        }

        liveCaptionEngine.onStatusChanged = { [weak self] newStatus in
            guard let self else { return }
            self.captionStatus = newStatus
            self.speechPermission = SFSpeechRecognizer.authorizationStatus()
            if newStatus.isListening && self.settings.captionAudioSource == .systemAudio {
                self.systemAudioSetupState = .ready
                if !self.settings.hasVerifiedSystemAudioPermission {
                    self.settings.hasVerifiedSystemAudioPermission = true
                }
                self.autoCompleteSetupIfCoreGranted()
            } else if case .permissionRequired(let msg) = newStatus,
                      self.settings.captionAudioSource == .systemAudio,
                      (msg.contains("시스템 오디오") || msg.lowercased().contains("system audio")) {
                self.systemAudioSetupState = .failed(msg)
                if self.settings.hasVerifiedSystemAudioPermission {
                    self.settings.hasVerifiedSystemAudioPermission = false
                }
            }
        }

        liveCaptionEngine.onPartialTextChanged = { [weak self] partial in
            self?.liveCaptionText = partial
        }

        liveCaptionEngine.onFinalUtterance = { [weak self] text in
            guard let self else { return }
            self.sessionTranscript.append(
                CallTranscriptEntry(
                    timestamp: Date(),
                    text: text,
                    outputMode: self.settings.outputMode,
                    speaker: .remote
                )
            )
        }

        liveCaptionEngine.onAudioLevelChanged = { [weak self] level in
            self?.incomingAudioLevel = level
        }

        liveCaptionEngine.onSilenceHintChanged = { [weak self] show in
            self?.showCaptionSilenceHint = show
        }

        micDictationEngine.onStatusChanged = { [weak self] newStatus in
            guard let self else { return }
            self.dictationStatus = newStatus
            self.microphonePermission = AVCaptureDevice.authorizationStatus(for: .audio)
            self.speechPermission = SFSpeechRecognizer.authorizationStatus()
        }

        micDictationEngine.onComposedTextChanged = { [weak self] text in
            self?.inputText = text
        }

        micDictationEngine.onAudioLevelChanged = { [weak self] level in
            self?.dictationLevel = level
        }

        callActivityMonitor.onActiveCallChanged = { [weak self] detected in
            self?.handleActiveCallDetected(detected)
        }
    }
}
