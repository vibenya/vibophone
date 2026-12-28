import XCTest
@testable import MusicCore

final class HarmonyGrooveTests: XCTestCase {
    private let c = HarmonyChord(root:60,minor:false)
    private let f = HarmonyChord(root:65,minor:false)
    private func recorded() -> HarmonyLoop {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:c)
        loop.arm(atTime:9); loop.select(c,atTime:10); loop.select(f,atTime:10.5)
        loop.prepareBuffer(atTime:10.5); _ = loop.sample()
        return loop
    }
    func testEarlyCloseWaitsForAlignedBoundaryWithoutRestartingFinalChord() {
        let loop = recorded()
        loop.release(atTime:10.98,groove:.init(periodSeconds:0.25,phaseSeconds:0.23,atTime:10.98))
        XCTAssertEqual(loop.duration,1,accuracy:1e-12)
        loop.prepareBuffer(atTime:10.98)
        for _ in 0..<160 { XCTAssertEqual(loop.sample(),f) }
        XCTAssertEqual(loop.sample(),c)
        XCTAssertEqual(loop.position,1.0/8000,accuracy:1e-9)
    }
    func testLateCloseEntersAlreadyProgressedCycleAndKeepsRecordedEvents() {
        let loop = recorded()
        loop.release(atTime:11.03,groove:.init(periodSeconds:0.25,phaseSeconds:0.03,atTime:11.03))
        XCTAssertEqual(loop.duration,1,accuracy:1e-12)
        XCTAssertEqual(loop.snapshot().events.map(\.time),[0,0.5])
        loop.prepareBuffer(atTime:11.03)
        XCTAssertEqual(loop.position,0.03,accuracy:1e-8)
        XCTAssertEqual(loop.sample(),c)
        for _ in 241..<4000 { _ = loop.sample() }
        XCTAssertEqual(loop.sample(),f)
    }
    func testSustainedFarAwayAndStaleGroovesRemainFreeAndLastGestureIsNeverDropped() {
        let free = recorded(); free.release(atTime:11.03)
        XCTAssertEqual(free.duration,1.03,accuracy:1e-12)
        let distant = recorded(); distant.release(atTime:11.3,groove:.init(periodSeconds:1,phaseSeconds:0.3,atTime:11.3))
        XCTAssertEqual(distant.duration,1.3,accuracy:1e-12)
        let stale = recorded(); stale.release(atTime:11.03,groove:.init(periodSeconds:0.25,phaseSeconds:0,atTime:10))
        XCTAssertEqual(stale.duration,1.03,accuracy:1e-12)
        let gesture = recorded(); gesture.select(c,atTime:11.01)
        gesture.release(atTime:11.03,groove:.init(periodSeconds:0.25,phaseSeconds:0.03,atTime:11.03))
        XCTAssertEqual(gesture.duration,1.03,accuracy:1e-12)
        XCTAssertEqual(gesture.snapshot().events.count,3)
    }
    func testSwingSnapshotUsesRenderedPairAndSpeedAndPadKeepsItsPhase() {
        let synth = HarmonySynth(sampleRate:8000)
        var motion = HarmonyMotion(); motion.rate = 1; motion.swing = 1
        synth.setMotion(motion); synth.prepareBuffer(atTime:10,playbackRate:2)
        synth.setChord(c,audible:true,style:.arpeggio)
        XCTAssertEqual(synth.grooveSnapshot!.periodSeconds,0.08,accuracy:1e-12)
        for _ in 0..<200 { _ = synth.sample() }
        synth.prepareBuffer(atTime:10.025,playbackRate:2)
        let arpPhase = synth.grooveSnapshot!.phaseSeconds
        synth.setChord(f,audible:true,style:.arpeggio)
        XCTAssertEqual(synth.grooveSnapshot!.phaseSeconds,arpPhase,accuracy:1e-12)
        motion.padMotion = .pulse; motion.padRate = 1; motion.depth = 1
        synth.setMotion(motion); synth.prepareBuffer(atTime:11)
        synth.setChord(c,audible:true,style:.pad)
        for _ in 0..<800 { _ = synth.sample() }
        synth.prepareBuffer(atTime:11.1)
        let pad = synth.grooveSnapshot!
        XCTAssertEqual(pad.periodSeconds,0.5,accuracy:1e-12)
        XCTAssertEqual(pad.phaseSeconds,0.1,accuracy:1e-10)
        synth.setChord(f,audible:true,style:.pad)
        XCTAssertEqual(synth.grooveSnapshot!.phaseSeconds,pad.phaseSeconds,accuracy:1e-12)
        motion.padMotion = .sustained; synth.setMotion(motion); synth.prepareBuffer(atTime:11.1)
        XCTAssertNil(synth.grooveSnapshot)
    }
    func testCaptureAccumulatesMusicalTimeAcrossSpeedChangesAndPlaybackMatches() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:c)
        loop.setCaptureRate(2,atTime:9)
        loop.arm(atTime:9); loop.select(c,atTime:10); loop.select(f,atTime:10.25)
        loop.setCaptureRate(0.5,atTime:10.5)
        loop.select(c,atTime:11.5); loop.release(atTime:12.5)
        XCTAssertEqual(loop.duration,2,accuracy:1e-12)
        XCTAssertEqual(loop.snapshot().events.map(\.time),[0,0.5,1.5])
        loop.prepareBuffer(atTime:12.5,playbackRate:0.5)
        for _ in 0..<8000 { XCTAssertEqual(loop.sample(),c) }
        XCTAssertEqual(loop.sample(),f)
        loop.prepareBuffer(atTime:13.5,playbackRate:2)
        XCTAssertEqual(loop.position,0.25003125,accuracy:1e-9)
    }
    func testFractionalSpeedKeepsClockRemainderAcrossManyUnevenPeriods() {
        let h = HarmonyLoop(sampleRate:8000,initialChord:c)
        XCTAssertTrue(h.restore(.init(duration:0.2037,events:[.init(time:0,chord:c),.init(time:0.1,chord:f)],muted:false,chord:c)))
        h.setPlaying(true); h.prepareBuffer(playbackRate:1.3)
        for _ in 0..<80_000 { _ = h.sample() }
        let expected = (10*1.3).truncatingRemainder(dividingBy:0.2037)/0.2037
        XCTAssertEqual(h.position,expected,accuracy:1e-8,"Fractional remainder must survive each loop wrap")
    }

    func testPausingAnEarlyCloseKeepsHeardChordAndCancelsScheduledWait() {
        let h = recorded()
        h.release(atTime:10.98,groove:.init(periodSeconds:0.25,phaseSeconds:0.23,atTime:10.98))
        h.prepareBuffer(atTime:10.98)
        XCTAssertEqual(h.sample(),f)
        h.setPlaying(false)
        XCTAssertEqual(h.snapshot().chord,f)
        h.prepareBuffer(atTime:10.981)
        h.setPlaying(true); h.prepareBuffer(atTime:10.985)
        XCTAssertFalse(h.presentation(atTime:10.985).awaitingStart)
        XCTAssertEqual(h.sample(),c)
    }

}
