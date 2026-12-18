import AVFoundation
import Foundation
import Speech

/// Events produced by a streaming caption backend (delivered off the main thread).
enum CaptionBackendEvent: Sendable {
    /// Tentative text for the audio currently being spoken; replaced by later volatile/final results.
    case volatile(String)
    /// Finalized text for a span of audio; will not change again.
    case final(String)
    /// The backend stopped with an unrecoverable error.
    case failed(String)
}

/// Minimal interface so LiveCaptionEngine (macOS 13+) can hold a macOS 26-only backend.
protocol CaptionStreamingBackend: AnyObject, Sendable {
    /// Called from the realtime capture thread with mono Float32 PCM at the capture's native rate.
    func append(_ buffer: AVAudioPCMBuffer)
    func stop()
}

/// macOS 26+ live transcription using SpeechAnalyzer + SpeechTranscriber.
/// Uses the system-managed on-device language model (downloaded via AssetInventory when missing)
/// and keeps ONE long-running analysis session, so continuous speech such as ARS/IVR prompts
/// is never cut mid-sentence by task rotation the way SFSpeechRecognizer requires.
@available(macOS 26.0, *)
final class AnalyzerSpeechBackend: CaptionStreamingBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var analyzer: SpeechAnalyzer?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var targetFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?

    /// Locale from SpeechTranscriber's supported list equivalent to `locale`, or nil when this Mac cannot transcribe it.
    static func supportedLocale(for locale: Locale) async -> Locale? {
        await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    }

    /// Prepares the language model and starts analysis.
    /// Returns false (without throwing) when this Mac or locale is not supported, or when stop() was called meanwhile.
    func start(locale: Locale, onEvent: @escaping @Sendable (CaptionBackendEvent) -> Void) async throws -> Bool {
        guard let resolved = await Self.supportedLocale(for: locale) else {
            NSLog("[CallSpeak] SpeechTranscriber: locale %@ not supported on this Mac", locale.identifier)
            return false
        }

        let transcriber = SpeechTranscriber(
            locale: resolved,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: []
        )

        // Download/install the on-device language model if it is not present (or was purged by the system).
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            NSLog("[CallSpeak] SpeechTranscriber: downloading %@ language model…", resolved.identifier)
            try await request.downloadAndInstall()
        }

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            NSLog("[CallSpeak] SpeechTranscriber: no compatible audio format")
            return false
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()

        let resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    onEvent(result.isFinal ? .final(text) : .volatile(text))
                }
            } catch {
                if !Task.isCancelled {
                    onEvent(.failed(error.localizedDescription))
                }
            }
        }

        lock.lock()
        if stopped {
            lock.unlock()
            continuation.finish()
            resultsTask.cancel()
            return false
        }
        self.analyzer = analyzer
        self.continuation = continuation
        self.resultsTask = resultsTask
        self.targetFormat = format
        lock.unlock()

        do {
            try await analyzer.start(inputSequence: stream)
        } catch {
            stop()
            throw error
        }

        NSLog("[CallSpeak] SpeechTranscriber started (%@, %.0f Hz)", resolved.identifier, format.sampleRate)
        return !isStopped
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, let continuation, let target = targetFormat, buffer.frameLength > 0 else { return }

        if buffer.format == target {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }

        if converter == nil || converterInputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: target)
            converterInputFormat = buffer.format
        }
        guard let converter else { return }

        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }

        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, outStatus in
            if supplied {
                // .noDataNow (not .endOfStream) keeps the resampler state alive across buffers.
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }

        if status != .error, out.frameLength > 0 {
            continuation.yield(AnalyzerInput(buffer: out))
        }
    }

    func stop() {
        lock.lock()
        if stopped {
            lock.unlock()
            return
        }
        stopped = true
        let continuation = self.continuation
        let analyzer = self.analyzer
        let resultsTask = self.resultsTask
        self.continuation = nil
        self.analyzer = nil
        self.resultsTask = nil
        self.converter = nil
        self.converterInputFormat = nil
        lock.unlock()

        continuation?.finish()
        Task {
            await analyzer?.cancelAndFinishNow()
            resultsTask?.cancel()
        }
    }
}
