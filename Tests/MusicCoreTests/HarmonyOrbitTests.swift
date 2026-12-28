import XCTest
@testable import MusicCore

final class HarmonyOrbitTests: XCTestCase {
    private let c = HarmonyChord(root:60,minor:false)
    private let f = HarmonyChord(root:65,minor:false)
    private let g = HarmonyChord(root:67,minor:false)

    func testSimultaneousSelectionsRemainRoundTrippableAndOnlyKeepAudibleChoice() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:c)
        loop.arm(atTime:0); loop.select(c,atTime:1)
        loop.select(f,atTime:1); loop.select(g,atTime:1.5)
        loop.select(f,atTime:1.5); loop.release(atTime:2)
        XCTAssertEqual(loop.snapshot().events,[.init(time:0,chord:f)])
        XCTAssertTrue(loop.restore(loop.snapshot()),"Recorded changes must always satisfy persistence validation")
    }

    func testOutOfOrderChoiceDoesNotReplaceLiveHarmonyOrTimeline() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:c)
        loop.arm(atTime:0); loop.select(c,atTime:1); loop.select(f,atTime:1.5)
        loop.select(g,atTime:1.2); loop.prepareBuffer()
        XCTAssertEqual(loop.sample(),f)
        loop.release(atTime:2)
        XCTAssertEqual(loop.snapshot().events.map(\.chord),[c,f])
    }
    func testPresentationShowsOnlyPerformedCaptureAndExactClosedTiming() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:c)
        XCTAssertTrue(loop.presentation(atTime:0).events.isEmpty)
        loop.arm(atTime:0)
        XCTAssertTrue(loop.presentation(atTime:0.5).events.isEmpty)
        loop.select(c,atTime:1); loop.select(c,atTime:1.2); loop.select(f,atTime:1.5)
        let live = loop.presentation(atTime:1.8)
        XCTAssertTrue(live.recording)
        XCTAssertEqual(live.events.map(\.time),[0,0.5])
        XCTAssertEqual(live.timelineDuration,2)
        XCTAssertEqual(live.position,0.4,accuracy:0.000001)
        XCTAssertNil(live.nextEventIndex,"An unfinished recording has no predictable next chord")
        loop.release(atTime:2); loop.prepareBuffer()
        for _ in 0..<2000 { _ = loop.sample() }
        let closed = loop.presentation(atTime:2.25)
        XCTAssertFalse(closed.recording)
        XCTAssertEqual(closed.timelineDuration,1)
        XCTAssertEqual(closed.position,0.25,accuracy:0.000001)
        XCTAssertEqual(closed.nextEventIndex,1)
        for _ in 0..<4000 { _ = loop.sample() }
        XCTAssertEqual(loop.presentation(atTime:2.75).nextEventIndex,0)
        loop.arm(atTime:3)
        XCTAssertEqual(loop.presentation(atTime:3).events,closed.events,"Arming alone preserves the existing loop")
        loop.release(atTime:3.1,commit:false)
        XCTAssertEqual(loop.snapshot().events,closed.events)
    }

    func testProvisionalSpanIsStableBetweenDoublingsWithoutARecordingDeadline() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:c)
        loop.arm(atTime:0); loop.select(c,atTime:1)
        XCTAssertEqual(loop.presentation(atTime:1.2).timelineDuration,2)
        XCTAssertEqual(loop.presentation(atTime:2.9).timelineDuration,2)
        XCTAssertEqual(loop.presentation(atTime:3.1).timelineDuration,4)
        XCTAssertEqual(loop.presentation(atTime:8).timelineDuration,8)
        XCTAssertEqual(loop.presentation(atTime:39).timelineDuration,64)
        XCTAssertEqual(loop.presentation(atTime:50).timelineDuration,64)
        XCTAssertEqual(loop.presentation(atTime:50).position,49/64,accuracy:0.000001)
        XCTAssertTrue(loop.presentation(atTime:.nan).position.isFinite)
    }

    func testModeReconciliationUpdatesAllHarmonyWithoutMovingTime() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:c)
        loop.arm(atTime:0); loop.select(c,atTime:1); loop.select(f,atTime:1.5); loop.release(atTime:2)
        loop.prepareBuffer()
        for _ in 0..<2000 { _ = loop.sample() }
        let before = loop.position
        let circle = HarmonyCircle(tonic:60,mode:.minor)
        loop.reconcile(with:circle); loop.prepareBuffer()
        XCTAssertEqual(loop.position,before)
        XCTAssertEqual(loop.duration,1)
        XCTAssertEqual(loop.sample(),HarmonyChord(root:60,minor:true))
        XCTAssertEqual(loop.snapshot().events.map(\.chord),[.init(root:60,minor:true),.init(root:65,minor:true)])
        XCTAssertEqual(loop.snapshot().events.map(\.time),[0,0.5])
        loop.setPlaying(false); loop.prepareBuffer()
        loop.reconcile(with:HarmonyCircle(tonic:60,mode:.major)); loop.prepareBuffer()
        XCTAssertEqual(loop.sample(),c,"A paused sounding chord must reconcile too")
    }

    func testUpcomingChangeSkipsAnUnchangedWrapAndSingleChordHasNoPrediction() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:c)
        loop.arm(atTime:0); loop.select(c,atTime:1); loop.release(atTime:2)
        XCTAssertNil(loop.presentation(atTime:2).nextEventIndex)
        loop.arm(atTime:3); loop.select(c,atTime:4)
        loop.select(f,atTime:4.25); loop.select(c,atTime:4.5); loop.release(atTime:5)
        loop.prepareBuffer()
        for _ in 0..<6000 { _ = loop.sample() }
        XCTAssertEqual(loop.presentation(atTime:5.75).nextEventIndex,1,
                       "The next true change is F after the wrap, not the repeated C at phase zero")
    }

    func testCaptureContinuesPastFormerLimitUntilPerformerClosesIt() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:c)
        loop.arm(atTime:0)
        loop.select(c,atTime:51); loop.select(f,atTime:52)
        XCTAssertTrue(loop.recording)
        XCTAssertEqual(loop.presentation(atTime:95).timelineDuration,64)
        loop.select(g,atTime:95)
        XCTAssertTrue(loop.recording)
        loop.release(atTime:96)
        XCTAssertFalse(loop.recording)
        XCTAssertFalse(loop.armed)
        XCTAssertTrue(loop.playing)
        XCTAssertEqual(loop.duration,45)
        XCTAssertEqual(loop.snapshot().events,[.init(time:0,chord:c),.init(time:1,chord:f),.init(time:44,chord:g)])
        XCTAssertTrue(loop.restore(loop.snapshot()))
    }

    func testPendingKeyAndModeChangesSurviveImmediatePauseAndRestore() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:c)
        loop.arm(atTime:0); loop.select(c,atTime:1); loop.select(f,atTime:1.5); loop.release(atTime:2)
        loop.prepareBuffer()
        for _ in 0..<6000 { _ = loop.sample() }
        loop.transpose(semitones:2)
        loop.reconcile(with:HarmonyCircle(tonic:62,mode:.minor))
        // Suspension can arrive before audio consumes either pending update.
        loop.setPlaying(false)
        let saved = loop.snapshot()
        XCTAssertEqual(saved.chord,HarmonyChord(root:67,minor:true))
        XCTAssertEqual(saved.events.map(\.chord),[.init(root:62,minor:true),.init(root:67,minor:true)])
        let restored = HarmonyLoop(sampleRate:8000,initialChord:c)
        XCTAssertTrue(restored.restore(saved)); restored.prepareBuffer()
        XCTAssertEqual(restored.sample(),saved.chord)
        XCTAssertFalse(restored.playing)
    }

}
