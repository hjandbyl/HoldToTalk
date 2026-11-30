import XCTest
@testable import HoldToTalk

final class TranscriptRevealStateTests: XCTestCase {
    func testInitialAppearanceCreatesSingleAnimatingSegment() {
        var state = TranscriptRevealState()

        state.update(to: "你好", at: 10.0)

        XCTAssertEqual(state.fullText, "你好")
        XCTAssertEqual(state.segments.count, 1)
        XCTAssertEqual(state.segments[0].text, "你好")
        XCTAssertEqual(state.segments[0].appearedAt, 10.0)
        XCTAssertTrue(state.hasActiveReveal(at: 10.0))
    }

    func testStreamingAppendPreservesInFlightSegmentTimestamps() {
        var state = TranscriptRevealState()

        state.update(to: "你好", at: 10.0)
        state.update(to: "你好，世界", at: 10.10)

        XCTAssertEqual(state.fullText, "你好，世界")
        XCTAssertEqual(state.segments.map(\.text), ["你好", "，世界"])
        XCTAssertEqual(state.segments.map(\.appearedAt), [10.0, 10.10])
        XCTAssertTrue(state.hasActiveReveal(at: 10.10))
    }

    func testSettledPrefixCollapsesWhileNewSuffixAnimates() {
        var state = TranscriptRevealState()

        state.update(to: "你好", at: 10.0)
        state.update(to: "你好，今天", at: 10.50)

        XCTAssertEqual(state.fullText, "你好，今天")
        XCTAssertEqual(state.segments.map(\.text), ["你好", "，今天"])
        XCTAssertEqual(state.segments.map(\.appearedAt), [nil, 10.50])

        state.pruneSettled(at: 10.50 + TranscriptRevealState.settleDuration)
        XCTAssertEqual(state.segments.count, 1)
        XCTAssertEqual(state.segments[0].text, "你好，今天")
        XCTAssertNil(state.segments[0].appearedAt)
        XCTAssertFalse(state.hasActiveReveal(at: 10.50 + TranscriptRevealState.settleDuration))
    }

    func testMidStreamRevisionKeepsCommonPrefixAndAnimatesChangedTail() {
        var state = TranscriptRevealState()

        state.update(to: "今天天起", at: 10.0)
        state.update(to: "今天天气不错", at: 10.12)

        XCTAssertEqual(state.fullText, "今天天气不错")
        XCTAssertEqual(state.segments.map(\.text), ["今天天", "气不错"])
        XCTAssertEqual(state.segments.map(\.appearedAt), [10.0, 10.12])
    }

    func testShorteningAndClearingPreserveStabilityAndResetCleanly() {
        var state = TranscriptRevealState()

        state.update(to: "测试文字内容", at: 10.0)
        state.pruneSettled(at: 11.0)
        state.update(to: "测试文字", at: 11.1)

        XCTAssertEqual(state.fullText, "测试文字")
        XCTAssertEqual(state.segments.map(\.text), ["测试文字"])
        XCTAssertEqual(state.segments.map(\.appearedAt), [nil])
        XCTAssertFalse(state.hasActiveReveal(at: 11.1))

        state.update(to: "", at: 11.2)
        XCTAssertTrue(state.segments.isEmpty)
        XCTAssertFalse(state.hasActiveReveal(at: 11.2))
    }
}
