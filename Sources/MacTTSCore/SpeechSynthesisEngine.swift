import AVFoundation
import Foundation

public struct SynthesisDiagnosticResult: Sendable {
    public let voiceName: String
    public let language: String
    public let bufferCount: Int
    public let totalFrames: Int
    public let peakAmplitude: Float
    public let sampleRate: Double
}

/// Manages AVSpeechSynthesizer buffer synthesis -> AudioOutputRouter scheduling.
/// Uses a fresh AVSpeechSynthesizer per chunk and a monotonic generation token to guarantee
/// zero overlapping voices and avoid macOS AVSpeechSynthesizer.write reuse issues.
@MainActor
public final class SpeechSynthesisEngine {
    public var onChunkStarted: ((Int, Int, String) -> Void)?
    public var onAllChunksCompleted: (() -> Void)?
    public var onError: ((String) -> Void)?

    private let router: AudioOutputRouter
    private let voiceCatalog: VoiceCatalog

    private var generation: UInt64 = 0
    private var activeSynthesizer: AVSpeechSynthesizer?
    private var chunks: [String] = []
    private var currentChunkIndex = 0
    private var activeVoiceIdentifier: String?
    private var activeRate: Float = AVSpeechUtteranceDefaultSpeechRate

    private var synthesisDoneForChunk = false
    private var scheduledBuffersRemaining = 0
    private var isPausedState = false
    private var waitingToAdvanceWhilePaused = false

    public init(router: AudioOutputRouter, voiceCatalog: VoiceCatalog = VoiceCatalog()) {
        self.router = router
        self.voiceCatalog = voiceCatalog
    }

    public func speak(
        chunks: [String],
        voiceIdentifier: String?,
        rate: Float,
        keepMicBridgeOnStop: Bool
    ) {
        // Flush any in-flight utterance without tearing down the router engines
        // that TTSCoordinator just configured for this playback session.
        resetSynthesizerState()
        router.flushTTSPlayback()
        guard !chunks.isEmpty else { return }

        generation &+= 1
        self.chunks = chunks
        self.currentChunkIndex = 0
        self.activeVoiceIdentifier = voiceIdentifier
        self.activeRate = clampRate(rate)
        self.isPausedState = false
        self.waitingToAdvanceWhilePaused = false

        startChunk(index: 0, expectedGeneration: generation)
    }

    public func pause() {
        guard !chunks.isEmpty, !isPausedState else { return }
        isPausedState = true
        router.pauseTTS()
    }

    public func resume() {
        guard isPausedState else { return }
        isPausedState = false
        do {
            try router.resumeTTS()
        } catch {
            onError?(error.localizedDescription)
            return
        }
        if waitingToAdvanceWhilePaused {
            waitingToAdvanceWhilePaused = false
            advanceAfterChunk(expectedGeneration: generation)
        }
    }

    public func stopPlayback(keepMicBridgeActive: Bool) {
        resetSynthesizerState()
        router.stopTTSPlayback(keepMicBridgeActive: keepMicBridgeActive)
    }

    private func resetSynthesizerState() {
        generation &+= 1
        activeSynthesizer?.stopSpeaking(at: .immediate)
        activeSynthesizer = nil
        chunks = []
        currentChunkIndex = 0
        synthesisDoneForChunk = false
        scheduledBuffersRemaining = 0
        isPausedState = false
        waitingToAdvanceWhilePaused = false
    }

    private func startChunk(index: Int, expectedGeneration: UInt64) {
        guard expectedGeneration == generation, index < chunks.count else { return }

        let text = chunks[index]
        currentChunkIndex = index
        synthesisDoneForChunk = false
        scheduledBuffersRemaining = 0
        onChunkStarted?(index + 1, chunks.count, text)

        let synth = AVSpeechSynthesizer()
        activeSynthesizer = synth

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voiceCatalog.resolveAVVoice(identifier: activeVoiceIdentifier, fallbackText: text)
        utterance.rate = activeRate
        utterance.volume = 1.0 // Final gain is controlled cleanly by AudioOutputRouter's mixer node.

        synth.write(utterance) { [weak self] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            let frameLength = pcm.frameLength
            let copiedBuffer: AVAudioPCMBuffer? = frameLength > 0 ? Self.copyPCMBuffer(pcm) : nil

            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == expectedGeneration else { return }

                    if frameLength == 0 {
                        self.synthesisDoneForChunk = true
                        self.checkChunkFinished(expectedGeneration: expectedGeneration)
                        return
                    }

                    guard let safeCopy = copiedBuffer else { return }
                    self.scheduledBuffersRemaining += 1

                    do {
                        try self.router.enqueueSpeechBuffer(safeCopy) { [weak self] in
                            DispatchQueue.main.async { [weak self] in
                                MainActor.assumeIsolated {
                                    guard let self, self.generation == expectedGeneration else { return }
                                    self.scheduledBuffersRemaining = max(0, self.scheduledBuffersRemaining - 1)
                                    self.checkChunkFinished(expectedGeneration: expectedGeneration)
                                }
                            }
                        }
                        if self.isPausedState {
                            self.router.pauseTTS()
                        }
                    } catch {
                        self.stopPlayback(keepMicBridgeActive: false)
                        self.onError?(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func checkChunkFinished(expectedGeneration: UInt64) {
        guard expectedGeneration == generation else { return }
        guard synthesisDoneForChunk && scheduledBuffersRemaining == 0 else { return }

        if isPausedState {
            waitingToAdvanceWhilePaused = true
            return
        }
        advanceAfterChunk(expectedGeneration: expectedGeneration)
    }

    private func advanceAfterChunk(expectedGeneration: UInt64) {
        guard expectedGeneration == generation else { return }
        let nextIndex = currentChunkIndex + 1
        if nextIndex < chunks.count {
            startChunk(index: nextIndex, expectedGeneration: expectedGeneration)
        } else {
            activeSynthesizer = nil
            chunks = []
            router.onTTSLevelChanged?(0)
            onAllChunksCompleted?()
        }
    }

    private func clampRate(_ rate: Float) -> Float {
        max(AVSpeechUtteranceMinimumSpeechRate, min(AVSpeechUtteranceMaximumSpeechRate, rate))
    }

    private nonisolated static func copyPCMBuffer(_ src: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let dst = AVAudioPCMBuffer(pcmFormat: src.format, frameCapacity: src.frameLength) else {
            return nil
        }
        dst.frameLength = src.frameLength
        let srcList = UnsafeMutableAudioBufferListPointer(src.mutableAudioBufferList)
        let dstList = UnsafeMutableAudioBufferListPointer(dst.mutableAudioBufferList)
        let count = min(srcList.count, dstList.count)
        for i in 0..<count {
            let bytes = Int(srcList[i].mDataByteSize)
            if let s = srcList[i].mData, let d = dstList[i].mData, bytes > 0 {
                memcpy(d, s, bytes)
                dstList[i].mDataByteSize = srcList[i].mDataByteSize
            }
        }
        return dst
    }

    /// Synthesizes text purely into PCM statistics (used for automated tests and verification).
    public nonisolated static func synthesizeDiagnosticPCM(
        text: String,
        voiceIdentifier: String? = nil,
        languageFallback: String = "ko-KR",
        rate: Float = AVSpeechUtteranceDefaultSpeechRate,
        timeoutSeconds: TimeInterval = 8.0
    ) -> SynthesisDiagnosticResult {
        let synth = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        if let voiceIdentifier, let exact = AVSpeechSynthesisVoice(identifier: voiceIdentifier) {
            utterance.voice = exact
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: languageFallback)
        }
        utterance.rate = max(AVSpeechUtteranceMinimumSpeechRate, min(AVSpeechUtteranceMaximumSpeechRate, rate))

        var bufferCount = 0
        var totalFrames = 0
        var peak: Float = 0
        var sampleRate: Double = 0
        var done = false

        synth.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                done = true
                return
            }
            bufferCount += 1
            totalFrames += Int(pcm.frameLength)
            if sampleRate == 0 {
                sampleRate = pcm.format.sampleRate
            }
            if let ch = pcm.floatChannelData {
                let n = Int(pcm.frameLength)
                for i in 0..<n {
                    peak = max(peak, abs(ch[0][i]))
                }
            }
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while !done && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }

        return SynthesisDiagnosticResult(
            voiceName: utterance.voice?.name ?? "Unknown",
            language: utterance.voice?.language ?? languageFallback,
            bufferCount: bufferCount,
            totalFrames: totalFrames,
            peakAmplitude: peak,
            sampleRate: sampleRate
        )
    }
}
