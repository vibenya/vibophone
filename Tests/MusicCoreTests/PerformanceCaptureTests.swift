import Dispatch
import Foundation
import XCTest
@testable import MusicCore

final class PerformanceCaptureTests: XCTestCase {
    func testExactFloatBitsAndEventsRemainAlignedAfterWrap() throws {
        let capture = PerformanceCapture(sampleRate: 4, duration: 1)
        let point = SurfacePoint(0.1, 0.2)
        let chord = HarmonyChord(root: 60, minor: false)
        capture.beginBuffer(frameCount: 3, capturing: true)
        capture.recordTouch(id: 0, kind: .attack, note: 60, point: point)
        capture.recordChord(chord)
        for frame in 0..<3 { capture.recordSample(left: Float(frame), right: -Float(frame)) }
        capture.endBuffer()
        capture.beginBuffer(frameCount: 3, capturing: true)
        capture.recordTouch(id: 1, kind: .attack, note: 62, point: point)
        capture.recordSample(left: Float(bitPattern: 0x7fc00123), right: -0.0)
        capture.recordTouch(id: 0, kind: .release, note: 60, point: point)
        capture.recordChord(nil)
        capture.recordSample(left: 4, right: -4)
        capture.recordSample(left: 5, right: -5)
        capture.endBuffer()

        let snapshot = try XCTUnwrap(capture.snapshot())
        XCTAssertEqual(snapshot.startFrame, 2)
        XCTAssertEqual(snapshot.endFrame, 6)
        let samples = snapshot.audio.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
        XCTAssertEqual(samples, [Float(2).bitPattern, Float(-2).bitPattern, 0x7fc00123, 0x80000000,
                                 Float(4).bitPattern, Float(-4).bitPattern, Float(5).bitPattern, Float(-5).bitPattern])
        XCTAssertEqual(snapshot.touches.map(\.frame), [0, 3, 4])
        XCTAssertEqual(snapshot.touches.map(\.kind), [.attack, .attack, .release])
        XCTAssertEqual(snapshot.touches.first?.point, point)
        XCTAssertEqual(snapshot.chords.map(\.frame), [0, 4])
        XCTAssertEqual(snapshot.chords.map(\.chord), [chord, nil])
        let updates = try XCTUnwrap(capture.visualUpdates(since: 4))
        XCTAssertEqual(updates.endFrame, 6)
        XCTAssertEqual(updates.touches.map(\.frame), [4])
    }

    func testGateKeepsPriorTakeAndStartsNewSegmentWithHeldContext() throws {
        let capture = PerformanceCapture(sampleRate: 8, duration: 1)
        let first = SurfacePoint(0.2, 0.3)
        let moved = SurfacePoint(0.4, 0.5)
        capture.beginBuffer(frameCount: 1, capturing: true)
        capture.updateTouch(id: 0, note: 60, point: first, attackRevision: 1)
        capture.recordSample(left: 0.2, right: 0.3)
        capture.endBuffer()
        capture.beginBuffer(frameCount: 2, capturing: false)
        capture.updateTouch(id: 0, note: 61, point: moved, attackRevision: 1)
        capture.recordSample(left: 10, right: 11)
        capture.recordSample(left: 12, right: 13)
        capture.endBuffer()
        XCTAssertEqual(capture.snapshot()?.endFrame, 1)

        capture.beginBuffer(frameCount: 2, capturing: true)
        capture.updateTouch(id: 0, note: 61, point: moved, attackRevision: 1)
        capture.recordSample(left: 0.4, right: 0.5)
        capture.updateTouch(id: 0, note: 61, point: nil, attackRevision: 1)
        capture.recordSample(left: 0.6, right: 0.7)
        capture.endBuffer()
        let snapshot = try XCTUnwrap(capture.snapshot())
        XCTAssertEqual(snapshot.startFrame, 3)
        XCTAssertEqual(snapshot.endFrame, 5)
        XCTAssertEqual(snapshot.audio.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }, [0.4, 0.5, 0.6, 0.7])
        XCTAssertEqual(snapshot.touches.map(\.frame), [0, 1, 4])
        XCTAssertEqual(snapshot.touches.map(\.kind), [.attack, .move, .release])
        XCTAssertEqual(capture.visualUpdates(since: 1)?.touches, snapshot.touches)
    }

    func testEventOverflowShortensPCMAndKeepsHeldState() throws {
        let capture = PerformanceCapture(sampleRate: 8, duration: 1, eventCapacity: 2)
        let point = SurfacePoint(0.2, 0.4)
        capture.beginBuffer(frameCount: 3, capturing: true)
        capture.recordTouch(id: 0, kind: .attack, note: 61, point: point)
        capture.recordTouch(id: 1, kind: .attack, note: 62, point: point)
        capture.recordSample(left: 1, right: 1)
        capture.recordTouch(id: 2, kind: .attack, note: 63, point: point)
        capture.recordSample(left: 2, right: 2)
        capture.recordSample(left: 3, right: 3)
        capture.endBuffer()

        let snapshot = try XCTUnwrap(capture.snapshot())
        XCTAssertEqual(snapshot.startFrame, 1)
        XCTAssertEqual(snapshot.endFrame, 3)
        XCTAssertEqual(snapshot.touches.map(\.id), [0, 1, 2])
        XCTAssertEqual(snapshot.touches.map(\.frame), [0, 0, 1])
        XCTAssertEqual(snapshot.audio.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }, [2, 2, 3, 3])
    }

    func testHeldAttackPrecedesSameSampleMoveAtWindowEdge() throws {
        let capture = PerformanceCapture(sampleRate: 2, duration: 1)
        let first = SurfacePoint(0.1, 0.1)
        let last = SurfacePoint(0.2, 0.2)
        capture.beginBuffer(frameCount: 3, capturing: true)
        capture.updateTouch(id: 0, note: 60, point: first, attackRevision: 1)
        capture.updateTouch(id: 0, note: 61, point: last, attackRevision: 1)
        for _ in 0..<3 { capture.recordSample(left: 0, right: 0) }
        capture.endBuffer()
        let snapshot = try XCTUnwrap(capture.snapshot())
        XCTAssertEqual(snapshot.startFrame, 1)
        XCTAssertEqual(snapshot.touches.map(\.frame), [0, 0])
        XCTAssertEqual(snapshot.touches.map(\.kind), [.attack, .move])
        XCTAssertEqual(snapshot.touches.map(\.point), [first, last])
    }

    func testConcurrentSnapshotsKeepStereoAndFramesIntact() throws {
        let capture = PerformanceCapture(sampleRate: 128, duration: 1)
        let writer = DispatchQueue(label: "PerformanceCaptureTests.writer")
        let initialPublication = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        writer.async {
            for buffer in 0..<2_000 {
                capture.beginBuffer(frameCount: 8, capturing: true)
                for i in 0..<8 {
                    let sample = Float(buffer * 8 + i)
                    capture.recordSample(left: sample, right: -sample)
                }
                capture.endBuffer()
                if buffer == 0 { initialPublication.signal() }
            }
            done.signal()
        }
        XCTAssertEqual(initialPublication.wait(timeout: .now() + 2), .success)
        for _ in 0..<250 {
            guard let snapshot = capture.snapshot() else { continue }
            snapshot.audio.withUnsafeBytes {
                let samples = $0.bindMemory(to: Float.self)
                XCTAssertEqual(samples.count, Int(snapshot.endFrame - snapshot.startFrame) * 2)
                for i in 0..<(samples.count / 2) {
                    let frame = Float(snapshot.startFrame + Int64(i))
                    XCTAssertEqual(samples[i * 2], frame)
                    XCTAssertEqual(samples[i * 2 + 1], -frame)
                }
            }
        }
        XCTAssertEqual(done.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(capture.snapshot()?.endFrame, 16_000)
    }

    func testLoopTouchUsesRenderedFrameAndLatchedPitch() throws {
        let capture = PerformanceCapture(sampleRate: 8_000, duration: 1)
        let loop = LiveLooper(sampleRate: 8_000, maximumSeconds: 1)
        loop.performanceCapture = capture
        loop.playbackHarmony = HarmonyChord(root: 65, minor: false)
        let point = SurfacePoint(0.2, 0.7)
        var on = MelodicFrame()
        on.first = 128 | 60 | (1 << 16)
        on.touch0 = point
        var move = on
        move.first += 2
        var off = move
        off.first &= ~128
        let loopEvents = [MelodicEvent(time: 0, state: on), .init(time: 0.005, state: move), .init(time: 0.01, state: off)]
        let pcm = Data(count: 800 * 8)
        XCTAssertTrue(loop.restore(.init(sampleRate: 8_000, muted: 0, layers: [pcm, Data(), Data(), Data()], positions: [0,0,0,0],
                                         melodies: [.init(duration: 0.1, events: loopEvents), nil, nil, nil])))
        loop.start()
        capture.beginBuffer(frameCount: 90, capturing: true)
        loop.prepareBuffer()
        for _ in 0..<90 {
            let value = loop.process(left: 0, right: 0)
            capture.recordSample(left: value.0, right: value.1)
        }
        capture.endBuffer()
        let touches = try XCTUnwrap(capture.snapshot()).touches
        XCTAssertEqual(touches.map(\.frame), [0, 40, 80])
        XCTAssertEqual(touches.map(\.id), [3, 3, 3])
        XCTAssertEqual(touches.map(\.kind), [.attack, .move, .release])
        XCTAssertEqual(touches.map(\.note), [65, 67, 67])
    }
}
