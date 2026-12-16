import AVFoundation
import CoreAudio
import XCTest
@testable import MacTTSCore

final class MacTTSCoreTests: XCTestCase {

    // MARK: - TextChunker

    func testEmptyAndWhitespaceTextRejected() {
        XCTAssertTrue(TextChunker.split("").isEmpty)
        XCTAssertTrue(TextChunker.split("   \n\t  ").isEmpty)
    }

    func testPhoneDialerSanitizesAndBuildsTelURL() {
        XCTAssertEqual(PhoneDialer.sanitize("010-1234-5678"), "01012345678")
        XCTAssertEqual(PhoneDialer.sanitize("+82 10-9876-5432"), "+821098765432")
        XCTAssertEqual(PhoneDialer.dialURL(for: "010 1234 5678")?.absoluteString, "tel://01012345678")
        XCTAssertNil(PhoneDialer.dialURL(for: "abc"))
    }

    func testCallTranscriptFormattingIncludesEntriesAndFilename() {
        let entries = [
            CallTranscriptEntry(text: "안녕하세요. 통화 테스트입니다.", outputMode: .callTTSOnly, speaker: .me),
            CallTranscriptEntry(text: "네, 잘 들립니다. 무엇을 도와드릴까요?", outputMode: .callTTSOnly, speaker: .remote),
            CallTranscriptEntry(text: "잠시만 기다려 주세요.", outputMode: .callTTSOnly, speaker: .me)
        ]
        let formatted = CallTranscriptFormatter.formatPlainText(entries: entries)
        XCTAssertTrue(formatted.contains("CallSpeak 통화 발화 기록"))
        XCTAssertTrue(formatted.contains("총 발화 수: 3건"))
        XCTAssertTrue(formatted.contains("나 · 통화 전달 (TTS 전용)"))
        XCTAssertTrue(formatted.contains("상대방 · 실시간 자막"))
        XCTAssertTrue(formatted.contains("안녕하세요. 통화 테스트입니다."))
        XCTAssertTrue(formatted.contains("네, 잘 들립니다. 무엇을 도와드릴까요?"))
        XCTAssertTrue(formatted.contains("잠시만 기다려 주세요."))
        let filename = CallTranscriptFormatter.defaultFilename()
        XCTAssertTrue(filename.hasPrefix("CallSpeak_통화기록_") && filename.hasSuffix(".txt"))
    }

    func testCallSummaryEngineProducesOnePageSummaryWithSchedulesAndActions() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let entries = [
            CallTranscriptEntry(timestamp: t0, text: "여보세요", outputMode: .callTTSOnly, speaker: .remote),
            CallTranscriptEntry(timestamp: t0.addingTimeInterval(3), text: "오늘 오후 세 시쯤 도착 예정인데, 문 앞에 두고 가도 괜찮을까요?", outputMode: .callTTSOnly, speaker: .remote),
            CallTranscriptEntry(timestamp: t0.addingTimeInterval(10), text: "네, 문 앞에 두시면 됩니다. 감사합니다.", outputMode: .callTTSOnly, speaker: .me),
            CallTranscriptEntry(timestamp: t0.addingTimeInterval(18), text: "네, 확인 감사합니다. 도착하면 문자 남겨 드리겠습니다.", outputMode: .callTTSOnly, speaker: .remote)
        ]

        let report = CallSummaryEngine.summarize(entries: entries, callTitle: "iPhone / FaceTime", lang: .korean)
        XCTAssertEqual(report.totalUtterances, 4)
        XCTAssertEqual(report.remoteCount, 3)
        XCTAssertEqual(report.myCount, 1)
        XCTAssertFalse(report.summaryBullets.isEmpty)
        XCTAssertTrue(report.schedulesAndTimes.contains(where: { $0.contains("오늘 오후 세 시") }))
        XCTAssertTrue(report.numbersAndAmounts.contains(where: { $0.contains("문 앞") }))
        XCTAssertTrue(report.requestsAndQuestions.contains(where: { $0.contains("괜찮을까요") }))
        XCTAssertTrue(report.actionItems.contains(where: { $0.contains("문자 남겨 드리겠습니다") }))

        let onePage = CallSummaryEngine.formatOnePagePlainText(entries: entries, callTitle: "iPhone / FaceTime", lang: .korean)
        XCTAssertTrue(onePage.contains("CallSpeak 통화 기록 · 1페이지 요약 리포트"))
        XCTAssertTrue(onePage.contains("[ 1. 전화 내용 핵심 요약 ]"))
        XCTAssertTrue(onePage.contains("[ 2. 주요 정보 · 일정 · 요청 · 후속 조치 ]"))
        XCTAssertTrue(onePage.contains("[ 3. 전체 대화 내용 ]"))
    }

    func testLiveCaptionAccumulatorCleanAndDedup() {
        XCTAssertEqual(LiveCaptionTextAccumulator.clean("  안녕   하세요 \n 반갑습니다  "), "안녕 하세요 반갑습니다")
        XCTAssertTrue(LiveCaptionTextAccumulator.shouldCommit(candidate: "안녕하세요", lastCommitted: nil, elapsedSinceLastCommit: 10))
        XCTAssertFalse(LiveCaptionTextAccumulator.shouldCommit(candidate: "   ", lastCommitted: nil, elapsedSinceLastCommit: 10))
        XCTAssertFalse(LiveCaptionTextAccumulator.shouldCommit(candidate: "안녕하세요", lastCommitted: "안녕하세요", elapsedSinceLastCommit: 1.0))
        XCTAssertTrue(LiveCaptionTextAccumulator.shouldCommit(candidate: "안녕하세요", lastCommitted: "안녕하세요", elapsedSinceLastCommit: 4.0))
    }

    func testMicDictationComposerJoinsBaseCommittedAndPartialCleanly() {
        XCTAssertEqual(
            MicDictationComposer.compose(base: "", committedSegments: [], livePartial: "안녕하세요"),
            "안녕하세요"
        )
        XCTAssertEqual(
            MicDictationComposer.compose(base: "기존 문장입니다.", committedSegments: ["첫 번째 말"], livePartial: "두 번째 말"),
            "기존 문장입니다. 첫 번째 말 두 번째 말"
        )
        XCTAssertEqual(
            MicDictationComposer.compose(base: "줄바꿈 뒤\n", committedSegments: [], livePartial: "바로 이어쓰기"),
            "줄바꿈 뒤\n바로 이어쓰기"
        )
        XCTAssertEqual(
            MicDictationComposer.compose(base: "그대로 유지", committedSegments: [], livePartial: "   "),
            "그대로 유지"
        )
    }

    func testIncomingAudioConvertsStereo48kToMono16kAndComputesRMS() {
        let stereo48k = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
        let frameCount: AVAudioFrameCount = 2400 // 50ms at 48kHz
        guard let src = AVAudioPCMBuffer(pcmFormat: stereo48k, frameCapacity: frameCount) else {
            XCTFail("Failed to allocate stereo buffer")
            return
        }
        src.frameLength = frameCount
        if let ch = src.floatChannelData {
            for i in 0..<Int(frameCount) {
                let sample = Float(sin(2.0 * Double.pi * 440.0 * Double(i) / 48_000.0)) * 0.4
                ch[0][i] = sample
                ch[1][i] = sample
            }
        }

        let rms = IncomingAudioCapturer.computeRMSLevel(src)
        XCTAssertGreaterThan(rms, 0.5)

        var converter: AVAudioConverter?
        var cachedFmt: AVAudioFormat?
        guard let mono16k = IncomingAudioCapturer.convertToSpeechMono16k(
            src,
            cachedConverter: &converter,
            cachedInputFormat: &cachedFmt
        ) else {
            XCTFail("Conversion to 16kHz mono failed")
            return
        }
        XCTAssertEqual(mono16k.format.sampleRate, 16_000, accuracy: 0.1)
        XCTAssertEqual(mono16k.format.channelCount, 1)
        XCTAssertGreaterThan(mono16k.frameLength, 700)
        XCTAssertGreaterThan(IncomingAudioCapturer.computeRMSLevel(mono16k), 0.3)

        // Fast speech path: non-interleaved Float32 passes through zero-copy without FIR resampling delay
        let fast = IncomingAudioCapturer.prepareFastSpeechBuffer(src)
        XCTAssertTrue(fast === src, "Non-interleaved Float32 should pass through zero-copy for lowest latency")

        // Interleaved stereo Float32 mixes down directly to native-rate mono Float32
        let interleavedFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)!
        let interleaved = AVAudioPCMBuffer(pcmFormat: interleavedFmt, frameCapacity: 512)!
        interleaved.frameLength = 512
        if let raw = UnsafeMutableAudioBufferListPointer(interleaved.mutableAudioBufferList).first?.mData {
            let ptr = raw.assumingMemoryBound(to: Float.self)
            for i in 0..<512 {
                ptr[i * 2] = 0.5
                ptr[i * 2 + 1] = 0.5
            }
        }
        guard let fastMono = IncomingAudioCapturer.prepareFastSpeechBuffer(interleaved) else {
            XCTFail("Interleaved mono mixdown failed")
            return
        }
        XCTAssertEqual(fastMono.format.sampleRate, 48_000, accuracy: 0.1)
        XCTAssertEqual(fastMono.format.channelCount, 1)
        XCTAssertFalse(fastMono.format.isInterleaved)
        XCTAssertEqual(fastMono.frameLength, 512)
        XCTAssertEqual(fastMono.floatChannelData?[0][0] ?? 0, 0.5, accuracy: 0.001)
    }

    func testAppSettingsDecodesLegacyPayloadWithoutCaptionKeys() throws {
        let legacyJSON = """
        {
          "rate": 0.5,
          "ttsVolume": 0.9,
          "micVolume": 0.85,
          "outputMode": "callTTSOnly",
          "enableMonitoring": true,
          "voiceFilter": "koreanAndEnglish",
          "showNoveltyVoices": false,
          "textSize": "medium",
          "appLanguage": "ko"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        XCTAssertEqual(decoded.outputMode, .callTTSOnly)
        XCTAssertEqual(decoded.captionLanguage, .korean)
        XCTAssertEqual(decoded.captionAudioSource, .systemAudio)
        XCTAssertTrue(decoded.autoStartCaptionsOnDial)
        XCTAssertTrue(decoded.autoSwitchEnabled)
        XCTAssertTrue(decoded.keepRunningInBackground)
        XCTAssertTrue(decoded.autoPopupWindowOnCall)
        XCTAssertFalse(decoded.hasCompletedInitialSetup)
    }

    func testCallProcessClassifierDetectsPhoneAndVoIPCallsWithoutFalsePositives() {
        // 1. iPhone Continuity / FaceTime daemon with active output -> detected immediately
        let avc = CallProcessClassifier.classify(
            bundleID: "",
            processName: "avconferenced",
            pid: 500,
            selfPID: 100,
            isRunningInput: false,
            isRunningOutput: true
        )
        XCTAssertEqual(avc?.appName, "iPhone / FaceTime")

        // 2. KakaoTalk playing a notification sound (output only, no mic) -> NOT a call
        let kakaoNotif = CallProcessClassifier.classify(
            bundleID: "com.kakao.KakaoTalkMac",
            processName: "KakaoTalk",
            pid: 501,
            selfPID: 100,
            isRunningInput: false,
            isRunningOutput: true
        )
        XCTAssertNil(kakaoNotif)

        // 3. KakaoTalk voice call (mic active) -> detected!
        let kakaoCall = CallProcessClassifier.classify(
            bundleID: "com.kakao.KakaoTalkMac",
            processName: "KakaoTalk",
            pid: 501,
            selfPID: 100,
            isRunningInput: true,
            isRunningOutput: true
        )
        XCTAssertEqual(kakaoCall?.appName, "KakaoTalk")

        // 4. Zoom meeting -> detected!
        let zoomCall = CallProcessClassifier.classify(
            bundleID: "us.zoom.xos",
            processName: "zoom.us",
            pid: 502,
            selfPID: 100,
            isRunningInput: true,
            isRunningOutput: true
        )
        XCTAssertEqual(zoomCall?.appName, "Zoom")

        // 5. Self PID and unrelated apps (Music/Safari) -> ignored
        XCTAssertNil(CallProcessClassifier.classify(
            bundleID: "com.apple.FaceTime",
            processName: "FaceTime",
            pid: 100,
            selfPID: 100,
            isRunningInput: true,
            isRunningOutput: true
        ))
        XCTAssertNil(CallProcessClassifier.classify(
            bundleID: "com.apple.Music",
            processName: "Music",
            pid: 503,
            selfPID: 100,
            isRunningInput: false,
            isRunningOutput: true
        ))
    }

    func testLongKoreanAndEnglishTextSplitsSafely() {
        let longText = """
        안녕하세요. Intel MacBook Pro에서 동작하는 범용 통화 지원 TTS 앱 테스트입니다. 긴 문장을 입력했을 때도 멈추지 않고 자연스럽게 구간별로 분할되어 재생되어야 합니다.
        This is a long English paragraph designed to verify that sentence boundaries, punctuation marks, and lengthy pasted text blocks are cleanly split into manageable chunks without dropping characters or causing synthesis stalls. Let us add one more sentence to exceed the chunk limit cleanly!
        """
        let chunks = TextChunker.split(longText, maxCharacters: 120)
        XCTAssertGreaterThanOrEqual(chunks.count, 3)
        for chunk in chunks {
            XCTAssertFalse(chunk.isEmpty)
            XCTAssertLessThanOrEqual(chunk.count, 130)
        }
    }

    // MARK: - VoiceCatalog

    func testInstalledVoicesDiscovery() {
        let catalog = VoiceCatalog()
        let voices = catalog.installedKoreanAndEnglishVoices(includeNovelty: false)
        XCTAssertFalse(voices.isEmpty, "At least one Korean or English voice should be installed on macOS.")
        XCTAssertTrue(voices.contains(where: \.isEnglish), "Expected installed English voice.")
        XCTAssertTrue(voices.contains(where: \.isKorean), "Expected installed Korean voice (e.g., Yuna) on this Mac.")
    }

    // MARK: - FeedbackGuard (Loop & Howling Prevention)

    func testFeedbackGuardBlocksSameDeviceLoop() {
        let blackHole = AudioDeviceInfo(
            deviceID: 200,
            uid: "BlackHole2ch_UID",
            name: "BlackHole 2ch",
            inputChannels: 2,
            outputChannels: 2,
            transportType: kAudioDeviceTransportTypeVirtual,
            isVirtual: true,
            isDefaultOutput: false,
            isDefaultInput: false
        )
        let speakers = AudioDeviceInfo(
            deviceID: 93,
            uid: "BuiltInSpeakerDevice",
            name: "MacBook Pro 스피커",
            inputChannels: 0,
            outputChannels: 2,
            transportType: kAudioDeviceTransportTypeBuiltIn,
            isVirtual: false,
            isDefaultOutput: true,
            isDefaultInput: false
        )

        let res = FeedbackGuard.validate(
            mode: .callMixedWithMic,
            virtualOutputDevice: blackHole,
            monitorDevice: speakers,
            microphoneDevice: blackHole,
            enableMonitoring: true
        )
        XCTAssertTrue(res.isBlocked)
        XCTAssertNotNil(res.blockingReason)
    }

    func testFeedbackGuardWarnsWhenVirtualDeviceIsDefaultOutput() {
        let blackHoleAsDefault = AudioDeviceInfo(
            deviceID: 200,
            uid: "BlackHole2ch_UID",
            name: "BlackHole 2ch",
            inputChannels: 2,
            outputChannels: 2,
            transportType: kAudioDeviceTransportTypeVirtual,
            isVirtual: true,
            isDefaultOutput: true,
            isDefaultInput: false
        )
        let speakers = AudioDeviceInfo(
            deviceID: 93,
            uid: "BuiltInSpeakerDevice",
            name: "MacBook Pro 스피커",
            inputChannels: 0,
            outputChannels: 2,
            transportType: kAudioDeviceTransportTypeBuiltIn,
            isVirtual: false,
            isDefaultOutput: false,
            isDefaultInput: false
        )

        let res = FeedbackGuard.validate(
            mode: .callTTSOnly,
            virtualOutputDevice: blackHoleAsDefault,
            monitorDevice: speakers,
            microphoneDevice: nil,
            enableMonitoring: true
        )
        XCTAssertFalse(res.isBlocked)
        XCTAssertTrue(res.warnings.contains(where: { $0.contains("루프 주의") }))
    }

    func testFeedbackGuardWarnsOnBuiltInSpeakerAndMicHowling() {
        let blackHole = AudioDeviceInfo(
            deviceID: 200,
            uid: "BlackHole2ch_UID",
            name: "BlackHole 2ch",
            inputChannels: 2,
            outputChannels: 2,
            transportType: kAudioDeviceTransportTypeVirtual,
            isVirtual: true,
            isDefaultOutput: false,
            isDefaultInput: false
        )
        let speakers = AudioDeviceInfo(
            deviceID: 93,
            uid: "BuiltInSpeakerDevice",
            name: "MacBook Pro 스피커",
            inputChannels: 0,
            outputChannels: 2,
            transportType: kAudioDeviceTransportTypeBuiltIn,
            isVirtual: false,
            isDefaultOutput: true,
            isDefaultInput: false
        )
        let mic = AudioDeviceInfo(
            deviceID: 100,
            uid: "BuiltInMicrophoneDevice",
            name: "MacBook Pro 마이크",
            inputChannels: 1,
            outputChannels: 0,
            transportType: kAudioDeviceTransportTypeBuiltIn,
            isVirtual: false,
            isDefaultOutput: false,
            isDefaultInput: true
        )

        let res = FeedbackGuard.validate(
            mode: .callMixedWithMic,
            virtualOutputDevice: blackHole,
            monitorDevice: speakers,
            microphoneDevice: mic,
            enableMonitoring: true
        )
        XCTAssertFalse(res.isBlocked)
        XCTAssertTrue(res.warnings.contains(where: { $0.contains("하울링 주의") }))
    }

    // MARK: - Ring Buffer

    func testStereoRingBufferPreservesSamples() {
        let ring = StereoAudioRingBuffer(capacityFrames: 4096)
        let srcL: [Float] = [0.25, 0.5, -0.5, 0.75]
        let srcR: [Float] = [-0.25, 0.1, 0.2, -0.75]
        srcL.withUnsafeBufferPointer { pL in
            srcR.withUnsafeBufferPointer { pR in
                ring.write(left: pL.baseAddress!, right: pR.baseAddress!, frameCount: 4)
            }
        }
        var dstL = [Float](repeating: 0, count: 6)
        var dstR = [Float](repeating: 0, count: 6)
        dstL.withUnsafeMutableBufferPointer { pL in
            dstR.withUnsafeMutableBufferPointer { pR in
                ring.read(left: pL.baseAddress!, right: pR.baseAddress!, frameCount: 6)
            }
        }
        XCTAssertEqual(Array(dstL.prefix(4)), srcL)
        XCTAssertEqual(Array(dstR.prefix(4)), srcR)
        XCTAssertEqual(dstL[4], 0)
        XCTAssertEqual(dstR[5], 0)
    }

    // MARK: - Settings Persistence & Privacy

    func testSettingsAndQuickPhrasesPersistenceWithoutInputHistory() {
        let suiteName = "com.tb.mactts.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults, suitePrefix: "test")
        var settings = AppSettings()
        settings.rate = 0.56
        settings.ttsVolume = 0.75
        settings.outputMode = .callTTSOnly
        store.saveSettings(settings)

        let loaded = store.loadSettings()
        XCTAssertEqual(loaded.rate, 0.56, accuracy: 0.001)
        XCTAssertEqual(loaded.ttsVolume, 0.75, accuracy: 0.001)
        XCTAssertEqual(loaded.outputMode, .callTTSOnly)

        let phrase = QuickPhrase(title: "인사", text: "안녕하세요, 잠시만 기다려 주세요.", shortcutSlot: 1)
        store.saveQuickPhrases([phrase])
        let loadedPhrases = store.loadQuickPhrases()
        XCTAssertEqual(loadedPhrases.count, 1)
        XCTAssertEqual(loadedPhrases.first?.shortcutSlot, 1)
    }

    // MARK: - Real AVSpeechSynthesizer PCM Signal Verification (Korean & English)

    func testRealKoreanAndEnglishPCMSynthesisProducesNonSilentAudio() {
        let ko = SpeechSynthesisEngine.synthesizeDiagnosticPCM(
            text: "안녕하세요. 한국어 음성 합성 신호 검증입니다.",
            languageFallback: "ko-KR"
        )
        XCTAssertGreaterThan(ko.bufferCount, 10, "Korean synthesis should produce PCM buffers")
        XCTAssertGreaterThan(ko.totalFrames, 5_000, "Korean synthesis should produce audible duration")
        XCTAssertGreaterThan(ko.peakAmplitude, 0.05, "Korean PCM audio must be non-silent")

        let en = SpeechSynthesisEngine.synthesizeDiagnosticPCM(
            text: "Hello, this is an English speech synthesis signal check.",
            languageFallback: "en-US"
        )
        XCTAssertGreaterThan(en.bufferCount, 10, "English synthesis should produce PCM buffers")
        XCTAssertGreaterThan(en.totalFrames, 5_000, "English synthesis should produce audible duration")
        XCTAssertGreaterThan(en.peakAmplitude, 0.05, "English PCM audio must be non-silent")
    }

    // MARK: - Coordinator Integration (Empty Input, Playback Controls, Queue, Rapid Restart)

    @MainActor
    func testCoordinatorPlaybackPauseResumeStopAndQueue() async throws {
        let suiteName = "com.tb.mactts.coord.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults, suitePrefix: "coord")
        let coordinator = TTSCoordinator(settingsStore: store)
        defer { coordinator.shutdownForAppTermination() }

        // 1. Empty text produces friendly Korean error
        coordinator.inputText = "   "
        coordinator.speakInputImmediately()
        if case .error(let msg) = coordinator.status {
            XCTAssertTrue(msg.contains("문장"))
        } else {
            XCTFail("Expected error on empty input")
        }

        // 2. Local preview playback + pause + resume + rapid restart (no overlap) + cancel all
        coordinator.settings.outputMode = .localPreview
        coordinator.settings.ttsVolume = 0.05 // keep quiet during automated test
        coordinator.speakTextImmediately("첫 번째 테스트 문장입니다. 일시 정지와 이어 읽기를 확인합니다.")
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(coordinator.status.isActive, "Expected active playback state, got \(coordinator.status)")

        coordinator.pausePlayback()
        XCTAssertTrue(coordinator.status.isPaused)

        coordinator.resumePlayback()
        XCTAssertTrue(coordinator.status.isSpeaking)

        // Rapid restart while speaking should cleanly replace without overlapping crash
        coordinator.speakTextImmediately("두 번째 문장으로 즉시 교체합니다.")
        coordinator.enqueueText("세 번째 대기열 문장입니다.")
        XCTAssertEqual(coordinator.queue.count, 1)

        try await Task.sleep(nanoseconds: 350_000_000)
        coordinator.cancelAllAndClearQueue()
        XCTAssertEqual(coordinator.status, .idle)
        XCTAssertTrue(coordinator.queue.isEmpty)
        XCTAssertNil(coordinator.activeItem)
    }

    @MainActor
    func testFullDurationKoreanAndEnglishSpeakerPlaybackCompletesCleanly() async throws {
        let suiteName = "com.tb.mactts.fullplay.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults, suitePrefix: "fullplay")
        let coordinator = TTSCoordinator(settingsStore: store)
        defer { coordinator.shutdownForAppTermination() }

        coordinator.settings.outputMode = .localPreview
        coordinator.settings.ttsVolume = 0.75

        // 1. Full Korean sentence to completion
        let koStart = Date()
        coordinator.speakTextImmediately("안녕하세요. 한국어 실제 스피커 재생 테스트입니다.")
        var koPeakLevel: Float = 0
        while Date().timeIntervalSince(koStart) < 10 {
            try await Task.sleep(nanoseconds: 100_000_000)
            koPeakLevel = max(koPeakLevel, coordinator.ttsLevel)
            if coordinator.status == .completed { break }
            if case .error(let msg) = coordinator.status {
                XCTFail("Korean playback error: \(msg)")
                break
            }
        }
        let koDuration = Date().timeIntervalSince(koStart)
        XCTAssertEqual(coordinator.status, .completed, "Korean playback should reach .completed")
        XCTAssertGreaterThan(koDuration, 1.0, "Korean sentence should play out in real time, not finish instantaneously")
        XCTAssertGreaterThan(koPeakLevel, 0.05, "Korean playback should register non-silent RMS signal")

        // 2. Full English sentence to completion
        if let enVoice = coordinator.allInstalledVoices.first(where: { $0.language == "en-US" && !$0.isNovelty }) {
            coordinator.settings.selectedVoiceIdentifier = enVoice.id
            let enStart = Date()
            coordinator.speakTextImmediately("Hello. This is an English speaker playback test.")
            var enPeakLevel: Float = 0
            while Date().timeIntervalSince(enStart) < 10 {
                try await Task.sleep(nanoseconds: 100_000_000)
                enPeakLevel = max(enPeakLevel, coordinator.ttsLevel)
                if coordinator.status == .completed { break }
                if case .error(let msg) = coordinator.status {
                    XCTFail("English playback error: \(msg)")
                    break
                }
            }
            let enDuration = Date().timeIntervalSince(enStart)
            XCTAssertEqual(coordinator.status, .completed, "English playback should reach .completed")
            XCTAssertGreaterThan(enDuration, 1.0, "English sentence should play out in real time")
            XCTAssertGreaterThan(enPeakLevel, 0.05, "English playback should register non-silent RMS signal")
        }
    }

    @MainActor
    func testCallTTSOnlyModeRoutesAudioToBlackHoleWhenInstalled() async throws {
        let suiteName = "com.tb.mactts.calltest.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults, suitePrefix: "calltest")
        let coordinator = TTSCoordinator(settingsStore: store)
        defer { coordinator.shutdownForAppTermination() }

        guard let blackHole = coordinator.virtualOutputDevices.first(where: { $0.name.localizedCaseInsensitiveContains("BlackHole") }) else {
            throw XCTSkip("BlackHole virtual audio device not installed")
        }

        XCTAssertTrue(blackHole.isBidirectionalVirtual, "BlackHole should have both input and output channels")

        // Optionally tap BlackHole input (simulating a call app microphone) ONLY when audio capture is already authorized,
        // so CLI tests never block on an interactive macOS TCC microphone permission prompt.
        let captureEngine = AVAudioEngine()
        var capturedPeak: Float = 0
        var captureStarted = false
        let micAuth = AVCaptureDevice.authorizationStatus(for: .audio)
        if micAuth == .authorized, let inputUnit = captureEngine.inputNode.audioUnit {
            var targetID = blackHole.deviceID
            let bindStatus = AudioUnitSetProperty(
                inputUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &targetID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if bindStatus == noErr {
                let fmt = captureEngine.inputNode.outputFormat(forBus: 0)
                if fmt.sampleRate > 0 && fmt.channelCount > 0 {
                    captureEngine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: fmt) { buffer, _ in
                        guard let ch = buffer.floatChannelData else { return }
                        let n = Int(buffer.frameLength)
                        var localPeak: Float = 0
                        for i in 0..<n {
                            localPeak = max(localPeak, abs(ch[0][i]))
                        }
                        if localPeak > capturedPeak {
                            capturedPeak = localPeak
                        }
                    }
                    captureEngine.prepare()
                    if (try? captureEngine.start()) != nil {
                        captureStarted = true
                    }
                }
            }
        }
        defer {
            if captureStarted {
                captureEngine.inputNode.removeTap(onBus: 0)
                captureEngine.stop()
            }
        }

        coordinator.settings.outputMode = .callTTSOnly
        coordinator.settings.selectedVirtualDeviceUID = blackHole.uid
        coordinator.settings.enableMonitoring = true
        coordinator.settings.ttsVolume = 0.85

        let start = Date()
        coordinator.speakTextImmediately("안녕하세요. 블랙홀 가상 마이크로 통화 음성 전달 테스트 중입니다.")
        var peakTTSLevel: Float = 0
        while Date().timeIntervalSince(start) < 10 {
            try await Task.sleep(nanoseconds: 100_000_000)
            peakTTSLevel = max(peakTTSLevel, coordinator.ttsLevel)
            if coordinator.status == .completed { break }
            if case .error(let msg) = coordinator.status {
                XCTFail("Call TTS-only playback error: \(msg)")
                break
            }
        }
        let duration = Date().timeIntervalSince(start)

        XCTAssertEqual(coordinator.status, .completed, "Call TTS-only playback should reach .completed")
        XCTAssertGreaterThan(duration, 1.0, "Call TTS-only playback should stream in real time to BlackHole")
        XCTAssertGreaterThan(peakTTSLevel, 0.05, "Call TTS-only output should register non-silent TTS signal")
        if captureStarted && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            XCTAssertGreaterThan(capturedPeak, 0.05, "BlackHole virtual microphone input should receive non-silent TTS audio")
        }
    }
}
