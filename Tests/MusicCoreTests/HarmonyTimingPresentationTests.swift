import XCTest
@testable import MusicCore

final class HarmonyTimingPresentationTests: XCTestCase {
    private let c = HarmonyChord(root:60,minor:false)
    private let f = HarmonyChord(root:65,minor:false)
    private let g = HarmonyChord(root:67,minor:false)

    func testRapidChangesThenLongHoldKeepExactAnglesAndTwoPlaybackCycles() {
        let h = HarmonyLoop(sampleRate:8000,initialChord:c)
        h.arm(atTime:99)
        for (time,chord) in [(0.0,c),(0.05,f),(0.10,g),(0.15,c),(0.20,f),(0.25,f),(0.50,f),(4.0,f)] {
            h.select(chord,atTime:100+time)
        }
        h.release(atTime:108)
        let saved = h.snapshot()
        XCTAssertEqual(saved.duration,8)
        XCTAssertEqual(saved.events.map(\.time),[0,0.05,0.10,0.15,0.20])
        XCTAssertEqual(saved.events.map(\.chord),[c,f,g,c,f])
        let display = h.presentation(atTime:108)
        for (event,expected) in zip(display.events,[0.0,0.00625,0.0125,0.01875,0.025]) {
            XCTAssertEqual(display.phase(of:event),expected,accuracy:1e-12)
        }
        h.prepareBuffer()
        var changes: [Int] = []
        var previous: HarmonyChord?
        for frame in 0..<128_000 {
            let chord = h.sample()
            if chord != previous { changes.append(frame); previous = chord }
            if frame == 32_000 {
                XCTAssertEqual(h.presentation(atTime:112).nextEventIndex,0)
                XCTAssertEqual(h.position,32_001.0/64_000,accuracy:1e-9)
            }
        }
        XCTAssertEqual(changes,[0,400,800,1200,1600,64000,64400,64800,65200,65600])
        XCTAssertEqual(h.snapshot(),saved,"Playback must not redistribute the performed burst or the long hold")
    }

    func testNextChangeTracksHeardEarlyAlignmentWithoutMovingRecordedAngleOrClock() {
        let h = HarmonyLoop(sampleRate:8000,initialChord:c)
        XCTAssertTrue(h.restore(.init(duration:0.2,events:[.init(time:0,chord:c),.init(time:0.108,chord:f)],muted:false,chord:c)))
        h.setPlaying(true); h.prepareBuffer()
        for _ in 0..<800 { _ = h.sample() }
        XCTAssertEqual(h.presentation(atTime:0.1).nextEventIndex,1)
        let alignment = PlaybackEventAlignment(sampleRate:8000)
        let mask = alignment.advanceMask(lead:.init(frames:0,spacing:800),harmony:h.nextPlaybackAttack())
        XCTAssertEqual(mask,2)
        h.advancePlaybackAttack(); XCTAssertEqual(h.sample(),f)
        let display = h.presentation(atTime:0.100125)
        XCTAssertEqual(display.position,0.100125/0.2,accuracy:1e-9)
        XCTAssertEqual(display.phase(of:display.events[1]),0.54,accuracy:1e-12)
        XCTAssertEqual(display.nextEventIndex,0,"Already-heard F is not an upcoming change during the 8ms alignment window")
        h.setMuted(false); h.prepareBuffer()
        XCTAssertEqual(h.presentation(atTime:0.100125).nextEventIndex,0)
    }

    func testSubWindowRapidChangesCannotBePulledAwayFromTheirTimeline() {
        let h = HarmonyLoop(sampleRate:8000,initialChord:c)
        XCTAssertTrue(h.restore(.init(duration:8,events:[.init(time:0,chord:c),.init(time:0.005,chord:f),.init(time:0.01,chord:g)],muted:false,chord:c)))
        h.setPlaying(true); h.prepareBuffer(); _ = h.sample()
        let alignment = PlaybackEventAlignment(sampleRate:8000)
        XCTAssertEqual(alignment.advanceMask(lead:.init(frames:0,spacing:800),harmony:h.nextPlaybackAttack()),0)
        for _ in 1..<40 { XCTAssertEqual(h.sample(),c) }
        XCTAssertEqual(h.sample(),f)
        for _ in 41..<80 { XCTAssertEqual(h.sample(),f) }
        XCTAssertEqual(h.sample(),g)
    }
}
