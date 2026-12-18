import XCTest
@testable import MacTTSCore

final class WhisperCaptionTests: XCTestCase {

    private func window(_ value: Float) -> [Float] {
        [Float](repeating: value, count: 512)
    }

    func testSegmenterEmitsUtteranceAfterPause() {
        var seg = SpeechSegmenter(pad: 0.064) // 2 windows of pre-roll / tail
        var out: [[Float]] = []
        for _ in 0..<5 { out += seg.accept(window(0), probability: 0.05) }
        XCTAssertFalse(seg.isSpeech)
        for _ in 0..<20 { out += seg.accept(window(1), probability: 0.9) }
        XCTAssertTrue(seg.isSpeech)
        XCTAssertNotNil(seg.currentSegment())
        for _ in 0..<30 { out += seg.accept(window(0), probability: 0.05) }
        XCTAssertFalse(seg.isSpeech)
        XCTAssertEqual(out.count, 1)
        // 2 pre-roll windows + 20 speech windows + 2 trailing windows.
        XCTAssertEqual(out[0].count, 24 * 512)
    }

    func testSegmenterIgnoresBlipsShorterThanMinimumSpeech() {
        var seg = SpeechSegmenter()
        var out: [[Float]] = []
        out += seg.accept(window(1), probability: 0.9)
        for _ in 0..<30 { out += seg.accept(window(0), probability: 0.0) }
        XCTAssertTrue(out.isEmpty)
        XCTAssertFalse(seg.isSpeech)
    }

    func testSegmenterSplitsVeryLongSpeech() {
        var seg = SpeechSegmenter(maxSpeech: 1.0)
        var out: [[Float]] = []
        for _ in 0..<70 { out += seg.accept(window(1), probability: 0.9) }
        XCTAssertGreaterThanOrEqual(out.count, 2)
        XCTAssertTrue(seg.isSpeech)
        XCTAssertEqual(seg.flush().count, 1)
    }

    func testWhisperTextFilter() {
        XCTAssertEqual(WhisperTextFilter.clean("  상담원 연결은   0번 "), "상담원 연결은 0번")
        XCTAssertEqual(WhisperTextFilter.clean("[BLANK_AUDIO]"), "")
        XCTAssertEqual(WhisperTextFilter.clean("(음악)"), "")
        XCTAssertEqual(WhisperTextFilter.clean("시청해 주셔서 감사합니다."), "")
        XCTAssertEqual(WhisperTextFilter.clean("Thank you for watching!"), "")
        XCTAssertEqual(WhisperTextFilter.clean("감사합니다."), "감사합니다.")
    }

    func testPartialAudioContextIsBounded() {
        XCTAssertEqual(WhisperCaptionBackend.partialAudioContext(sampleCount: 16_000), 256)
        XCTAssertEqual(WhisperCaptionBackend.partialAudioContext(sampleCount: 16_000 * 5), 378)
        XCTAssertEqual(WhisperCaptionBackend.partialAudioContext(sampleCount: 16_000 * 40), 1500)
    }
}
