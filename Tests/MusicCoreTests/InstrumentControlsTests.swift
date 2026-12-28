import XCTest
@testable import MusicCore

final class InstrumentControlsTests: XCTestCase {
    func testArpeggioDirectionsRangeAndRate() {
        var p = HarmonyMotion()
        p.pattern = .down; p.octaves = 2
        XCTAssertEqual((0..<8).map { p.tone(at:$0) },[6,5,4,3,2,1,0,6])
        p.pattern = .upDown; p.octaves = 1
        XCTAssertEqual((0..<8).map { p.tone(at:$0) },[0,1,2,3,2,1,0,1])
        p.rate = 0; let slow = p.stepSeconds
        p.rate = 1
        XCTAssertGreaterThan(slow,p.stepSeconds*8)
    }
    func testRendererUsesRateAndPatternAndCanChangeWhilePlaying() {
        let synth = HarmonySynth(sampleRate:8000)
        var motion = HarmonyMotion(); motion.rate = 1; motion.pattern = .down; motion.octaves = 2
        synth.setMotion(motion); synth.prepareBuffer()
        synth.setChord(.init(root:48,minor:false),audible:true,style:.arpeggio)
        XCTAssertEqual(synth.lastArpeggioNote,72)
        for _ in 0..<641 { _ = synth.sample() }
        XCTAssertEqual(synth.triggeredSteps,2)
        XCTAssertEqual(synth.lastArpeggioNote,67)
        motion.pattern = .up; synth.setMotion(motion); synth.prepareBuffer()
        for _ in 0..<640 { _ = synth.sample() }
        XCTAssertEqual(synth.lastArpeggioNote,55)
        synth.setChord(.init(root:48,minor:false),audible:false,style:.arpeggio)
        let steps = synth.triggeredSteps
        for _ in 0..<8000 { XCTAssertTrue(synth.sample().isFinite) }
        XCTAssertEqual(synth.triggeredSteps,steps,"Stopping preview cannot keep firing notes")
    }
    func testChordChangesKeepArpeggioClockStepAndExistingNoteUntilNextPulse() {
        let synth = HarmonySynth(sampleRate:8000)
        var motion = HarmonyMotion(); motion.rate = 1; motion.pattern = .up; motion.swing = 0
        synth.setMotion(motion); synth.prepareBuffer()
        synth.setChord(.init(root:48,minor:false),audible:true,style:.arpeggio)
        for _ in 0..<300 { _ = synth.sample() }
        synth.setChord(.init(root:50,minor:true),audible:true,style:.arpeggio)
        XCTAssertEqual(synth.triggeredSteps,1,"A new harmony cannot add an off-beat attack")
        XCTAssertEqual(synth.lastArpeggioNote,48,"The sounding step finishes under its original chord")
        for _ in 0..<340 { _ = synth.sample() }
        XCTAssertEqual(synth.triggeredSteps,1)
        _ = synth.sample()
        XCTAssertEqual(synth.triggeredSteps,2)
        XCTAssertEqual(synth.lastArpeggioNote,53,"The next step uses the new chord without restarting the pattern")
    }
    func testPadMotionChangesAmplitudeAndZeroDepthRemainsSteady() {
        var p = HarmonyMotion(); p.padMotion = .breathe; p.depth = 1
        XCTAssertEqual(p.padLevel(phase:0),0,accuracy:0.00001)
        XCTAssertEqual(p.padLevel(phase:0.5),1,accuracy:0.00001)
        p.depth = 0
        for i in 0..<10 { XCTAssertEqual(p.padLevel(phase:Double(i)/10),1) }
        p.padMotion = .sustained; p.depth = 1
        XCTAssertEqual(p.padLevel(phase:0),1)
    }
}
