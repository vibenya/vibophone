import XCTest
@testable import MusicCore

final class PerformanceMotionTests: XCTestCase {
    func testHoldSlideAndReleaseKeepIndependentContacts() {
        var motion = PerformanceMotion(sampleRate: 1_000)
        motion.ingest(.init(frame: 0, id: 1, kind: .attack, note: 60, point: .init(0.25, 0.5)))
        motion.ingest(.init(frame: 0, id: 2, kind: .attack, note: 64, point: .init(0.75, 0.5)))
        motion.ingest(.init(frame: 50, id: 1, kind: .move, note: 62, point: .init(0.4, 0.5)))
        motion.ingest(.init(frame: 70, id: 1, kind: .release, note: 62, point: .init(0.4, 0.5)))
        let marks = motion.marks(at: 100)
        XCTAssertTrue(marks.contains { $0.kind == .trail && $0.note == 60 })
        XCTAssertTrue(marks.contains { $0.kind == .head && $0.note == 62 && !$0.held })
        XCTAssertTrue(marks.contains { $0.kind == .head && $0.note == 64 && $0.held })
        XCTAssertEqual(motion.marks(at: 1_000).map(\.note), [64])
    }

    func testExportStabilizesNearbyRepeatWithoutChangingGestureOrTiming() {
        let events: [PerformanceTouchEvent] = [
            .init(frame: 0, id: 1, kind: .attack, note: 60, point: .init(0.2, 0.4)),
            .init(frame: 10, id: 1, kind: .release, note: 60, point: .init(0.2, 0.4)),
            .init(frame: 100, id: 2, kind: .attack, note: 60, point: .init(0.225, 0.4)),
            .init(frame: 100, id: 3, kind: .attack, note: 60, point: .init(0.24, 0.4)),
            .init(frame: 125, id: 2, kind: .move, note: 62, point: .init(0.325, 0.4))
        ]
        let replay = PerformanceMotion.stabilized(events, sampleRate: 1_000, surfaceAspect: 0.6)
        XCTAssertEqual(replay.map(\.frame), events.map(\.frame))
        XCTAssertEqual(replay.map(\.id), events.map(\.id))
        XCTAssertEqual(replay.map(\.note), events.map(\.note))
        XCTAssertEqual(replay[2].point.x, 0.2, accuracy: 0.005)
        XCTAssertEqual(replay[3].point, events[3].point)
        XCTAssertEqual(replay[4].point.x - replay[2].point.x, 0.1, accuracy: 0.0001)
    }

    func testExportSmoothsSlideJitterWithoutMovingAttackNoteChangesOrRelease() {
        let events: [PerformanceTouchEvent] = [
            .init(frame: 0, id: 1, kind: .attack, note: 60, point: .init(0.20, 0.40)),
            .init(frame: 20, id: 1, kind: .move, note: 60, point: .init(0.24, 0.408)),
            .init(frame: 30, id: 2, kind: .attack, note: 64, point: .init(0.25, 0.41)),
            .init(frame: 40, id: 1, kind: .move, note: 60, point: .init(0.28, 0.40)),
            .init(frame: 60, id: 1, kind: .move, note: 62, point: .init(0.31, 0.40)),
            .init(frame: 80, id: 1, kind: .move, note: 62, point: .init(0.34, 0.439)),
            .init(frame: 100, id: 1, kind: .release, note: 62, point: .init(0.37, 0.44))
        ]
        let replay = PerformanceMotion.stabilized(events, sampleRate: 1_000, surfaceAspect: 0.6)
        XCTAssertLessThan(replay[1].point.y, events[1].point.y - 0.001)
        XCTAssertEqual(replay[1].point.x, events[1].point.x, accuracy: 0.0001)
        for index in [0, 2, 4, 5, 6] { XCTAssertEqual(replay[index], events[index]) }
        XCTAssertEqual(replay.map(\.frame), events.map(\.frame))
        XCTAssertEqual(replay.map(\.kind), events.map(\.kind))
    }

    func testExportPreservesSlowGlideThroughUnevenEventIntervalsAndIntentionalTurn() {
        let points: [SurfacePoint] = [.init(0.2, 0.4), .init(0.2005, 0.4), .init(0.204, 0.4),
                                     .init(0.206, 0.4), .init(0.206, 0.42), .init(0.206, 0.44)]
        let frames: [Int64] = [0, 2, 16, 24, 40, 56]
        let events = points.indices.map { index in
            PerformanceTouchEvent(frame: frames[index], id: 1,
                                  kind: index == 0 ? .attack : index == points.count - 1 ? .release : .move,
                                  note: 60, point: points[index])
        }
        XCTAssertEqual(PerformanceMotion.stabilized(events, sampleRate: 1_000, surfaceAspect: 0.6), events)
    }
}
