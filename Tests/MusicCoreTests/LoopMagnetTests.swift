import XCTest
@testable import MusicCore

/// The loop magnet: a take closed near the anchor layer's period (or its
/// double or half) takes that period, and a take that also started near the
/// anchor's period start is pulled into phase with it.
final class LoopMagnetTests: XCTestCase {
    func makeLoop() -> LiveLooper { LiveLooper(sampleRate: 100, maximumSeconds: 2) }
    func record(_ loop: LiveLooper, slot: Int, frames: Int, hit: Int, level: Float = 0.5) {
        loop.beginCapture(track: slot); loop.prepareBuffer()
        for i in 0..<frames { _ = loop.process(left: i == hit ? level : 0, right: 0) }
        loop.endCapture(track: slot, commit: true); loop.prepareBuffer()
    }

    func testSnapTargetsArePeriodDoubleAndHalfWithinTolerance() {
        XCTAssertEqual(LiveLooper.magnetLength(performed: 80, reference: 73), 73)
        XCTAssertEqual(LiveLooper.magnetLength(performed: 67, reference: 73), 73)
        XCTAssertEqual(LiveLooper.magnetLength(performed: 150, reference: 73), 146)
        XCTAssertEqual(LiveLooper.magnetLength(performed: 38, reference: 73), 37)
        XCTAssertNil(LiveLooper.magnetLength(performed: 100, reference: 73), "Neither the period, its double nor its half")
        XCTAssertNil(LiveLooper.magnetLength(performed: 80, reference: 0))
    }

    func testLateStartedSlightlyLongTakeSnapsToTheAnchorPeriodAndPhase() {
        let loop = makeLoop()
        record(loop, slot: 0, frames: 73, hit: 3)
        for _ in 0..<3 { _ = loop.process(left: 0, right: 0) }   // the take starts 3 frames after the anchor's period start
        record(loop, slot: 1, frames: 80, hit: 1, level: 0.25)   // frame 0 sits inside the 3 ms edge fade
        XCTAssertEqual(loop.lengthFrames(track: 1), 73, "80 frames is within 10% of 73")
        XCTAssertEqual(loop.positionFrames(track: 1), loop.positionFrames(track: 0), "Pulled into the anchor's phase")
        // The new layer's frame 0 now sounds at the anchor's period start, so its
        // hit on frame 1 lands 2 frames before the anchor's hit on frame 3.
        var anchorHits: [Int] = [], newHits: [Int] = []
        for frame in 0..<146 {
            let out = loop.process(left: 0, right: 0).0
            if abs(out-0.5) < 0.01 { anchorHits.append(frame) } else if abs(out-0.25) < 0.01 { newHits.append(frame) }
        }
        XCTAssertEqual(anchorHits.count, 2); XCTAssertEqual(newHits.count, 2)
        for (a, n) in zip(anchorHits, newHits) { XCTAssertEqual((a-n+73) % 73, 2) }
    }

    func testDoubleLengthTakeSnapsToTwicePeriod() {
        let loop = makeLoop()
        record(loop, slot: 0, frames: 73, hit: 3)
        record(loop, slot: 1, frames: 150, hit: 1)
        XCTAssertEqual(loop.lengthFrames(track: 1), 146)
    }

    func testFarFromAnyPeriodTheTakeKeepsItsOwnLength() {
        let loop = makeLoop()
        record(loop, slot: 0, frames: 73, hit: 3)
        record(loop, slot: 1, frames: 100, hit: 1)
        XCTAssertEqual(loop.lengthFrames(track: 1), 100)
    }
}
