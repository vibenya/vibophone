import XCTest
@testable import MusicCore

final class LoopSlotGestureTests: XCTestCase {
    func testHorizontalDragFollowsFingerAndCommitsOnReleaseOnly() {
        var gesture = LoopSlotGesture()
        gesture.begin(at: 0, gain: 0.8)
        gesture.move(dx: 55, dy: 3, at: 0.5)
        XCTAssertFalse(gesture.pressing)
        XCTAssertEqual(gesture.feedback?.offset, 55)
        XCTAssertEqual(gesture.end(at: 0.5), .mute)
    }
    func testSwipeCanReturnAndThenCommitNaturallyInOtherDirection() {
        var gesture = LoopSlotGesture()
        gesture.begin(at: 0, gain: 1)
        gesture.move(dx: 60, dy: 0, at: 0.2)
        gesture.move(dx: 0, dy: 0, at: 0.4)
        XCTAssertFalse(gesture.feedback!.recognized)
        gesture.move(dx: -55, dy: 0, at: 0.6)
        XCTAssertEqual(gesture.end(at: 0.6), .mute)
    }
    func testReturnAndSystemCancellationPreserveLayer() {
        var gesture = LoopSlotGesture()
        gesture.begin(at: 0, gain: 1)
        gesture.move(dx: 60, dy: 0, at: 0.2)
        gesture.move(dx: 4, dy: 0, at: 0.5)
        XCTAssertEqual(gesture.end(at: 0.5), .cancel)
        gesture.begin(at: 1, gain: 1)
        gesture.move(dx: 60, dy: 0, at: 1.2)
        XCTAssertEqual(gesture.cancel(), .cancel)
        XCTAssertEqual(gesture.end(at: 1.3), .none)
    }
    func testVerticalDragAdjustsGainAndNeverMutesOrDeletes() {
        var gesture = LoopSlotGesture()
        gesture.begin(at: 0, gain: 0.5)
        gesture.move(dx: 2, dy: -32, at: 0.2)
        XCTAssertEqual(gesture.feedback?.gain ?? -1, 0.9, accuracy: 0.0001)
        gesture.move(dx: 90, dy: 120, at: 0.4)
        XCTAssertEqual(gesture.feedback?.gain, 0)
        XCTAssertEqual(gesture.end(at: 0.4), .cancel)
    }
    func testVolumeBoundaryImpactRequiresDirectionalEntryAndHysteresis() {
        var gesture = LoopSlotGesture()
        gesture.begin(at: 0, gain: 0.5)
        gesture.move(dx: 0, dy: 40, at: 0.1)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, true)
        gesture.move(dx: 0, dy: 42, at: 0.2)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, false)
        gesture.move(dx: 0, dy: 38, at: 0.3)
        gesture.move(dx: 0, dy: 40, at: 0.4)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, false, "Small reversals do not rearm")
        gesture.move(dx: 0, dy: 35, at: 0.5)
        gesture.move(dx: 0, dy: 40, at: 0.6)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, true)
        gesture.move(dx: 0, dy: -40, at: 0.7)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, true, "The upper boundary is independent")
        gesture.move(dx: 0, dy: -40, at: 0.8)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, false)
    }

    func testStartingAtBoundaryNeedsDepartureBeforeReturnAndCancelResets() {
        var gesture = LoopSlotGesture()
        gesture.begin(at: 0, gain: 1)
        gesture.move(dx: 0, dy: -20, at: 0.1)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, false)
        gesture.move(dx: 0, dy: 16, at: 0.2)
        gesture.move(dx: 0, dy: 0, at: 0.3)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, true)
        XCTAssertEqual(gesture.cancel(), .cancel)
        gesture.begin(at: 1, gain: 0)
        gesture.move(dx: 0, dy: 20, at: 1.1)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, false)
        gesture.move(dx: 0, dy: -16, at: 1.2)
        gesture.move(dx: 0, dy: 0, at: 1.3)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, true)
    }

    func testHorizontalAndInvalidGesturesNeverEmitVolumeImpact() {
        var gesture = LoopSlotGesture()
        gesture.begin(at: 0, gain: 0.5)
        gesture.move(dx: 50, dy: 0, at: 0.1)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, false)
        gesture.move(dx: 50, dy: 100, at: 0.2)
        XCTAssertEqual(gesture.feedback?.volumeBoundaryImpact, false)
        _ = gesture.cancel()
        gesture.begin(at: 1, gain: 0.5)
        gesture.move(dx: 20, dy: 20, at: 1.1)
        XCTAssertNil(gesture.feedback)
    }

    func testFlickSurvivesStationaryReleaseSampleButExpires() {
        var gesture = LoopSlotGesture()
        gesture.begin(at:0,gain:1)
        gesture.move(dx:26,dy:0,at:0.05)
        gesture.move(dx:26,dy:0,at:0.06)
        XCTAssertEqual(gesture.end(at:0.06),.mute)
        gesture.begin(at:1,gain:1)
        gesture.move(dx:26,dy:0,at:1.05)
        gesture.move(dx:26,dy:0,at:1.3)
        XCTAssertEqual(gesture.end(at:1.3),.cancel)
    }
    /// Tap-to-record: any stationary release is one tap. Deletion is arbitrated
    /// between complete taps, not by changing the drag gesture's meaning.
    func testEveryStationaryReleaseIsOneTapRegardlessOfDuration() {
        var gesture = LoopSlotGesture()
        gesture.begin(at: 0, gain: 1)
        gesture.move(dx: 4, dy: 6, at: 0.1)
        XCTAssertTrue(gesture.pressing)
        XCTAssertEqual(gesture.end(at: 0.1), .select)
        gesture.begin(at: 1, gain: 1)
        XCTAssertEqual(gesture.end(at: 1.4), .select, "A longer press on an empty ring is still only a tap")
        gesture.begin(at: 2, gain: 1)
        gesture.move(dx: .nan, dy: 0, at: 2.1)
        XCTAssertEqual(gesture.end(at: 2.2), .cancel)
    }

    func testSecondTapInsideWindowIsDoubleTapAndLaterTapStartsFresh() {
        var taps = LoopTapArbiter()
        XCTAssertEqual(taps.tap(at:10),.single)
        XCTAssertEqual(taps.tap(at:10.24),.double)
        XCTAssertEqual(taps.tap(at:10.40),.single,"A completed double tap cannot leak into the next take")
        XCTAssertEqual(taps.tap(at:10.90),.single,"A deliberate stop after the window remains a normal tap")
    }

    func testCancelledAndLateCallbacksCannotBecomeDoubleTap() {
        var taps = LoopTapArbiter()
        XCTAssertEqual(taps.tap(at:1),.single)
        taps.cancelSequence()
        XCTAssertEqual(taps.tap(at:1.1),.single)
        XCTAssertEqual(taps.tap(at:0.9),.ignored,"Out-of-order UIKit callbacks are ignored")
        XCTAssertEqual(taps.tap(at:.nan),.ignored)
    }
}
