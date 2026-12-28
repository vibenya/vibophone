import XCTest
@testable import MusicCore

final class PerformanceSelectionTests: XCTestCase {
    func testRecentPreservesPhrasingAndSuggestionFindsLatestSeparatedPhrase() {
        let activity = Array(repeating: false, count: 10)
            + Array(repeating: true, count: 38)
            + Array(repeating: false, count: 12)
            + Array(repeating: true, count: 32)
            + Array(repeating: false, count: 8)
        let selection = PerformanceSelection(activity: activity, binFrames: 100,
                                             sampleRate: 1_000, available: 200..<10_200)
        XCTAssertEqual(selection?.recent, 1_000..<9_700)
        XCTAssertEqual(selection?.suggested, 6_000..<9_700)
    }

    func testRepeatedLoopCanBoundSuggestionOverContinuousMusic() {
        let selection = PerformanceSelection(activity: Array(repeating: true, count: 96),
                                             binFrames: 100, sampleRate: 1_000, available: 0..<9_600,
                                             loopBoundaries: [500, 4_000, 7_500])
        XCTAssertEqual(selection?.recent, 0..<9_600)
        XCTAssertEqual(selection?.suggested, 4_000..<7_500)
    }

    func testSilentAndVeryShortCapturesAreHandled() {
        XCTAssertNil(PerformanceSelection(activity: [false], binFrames: 100,
                                          sampleRate: 1_000, available: 0..<100))
        let selection = PerformanceSelection(activity: [true], binFrames: 100,
                                             sampleRate: 1_000, available: 70..<130)
        XCTAssertEqual(selection?.recent, 70..<130)
        XCTAssertNil(selection?.suggested)
    }
}
