import XCTest
@testable import MusicCore

final class MusicCoreTests: XCTestCase {
    func testBluesChordFunctionsKeepTheirIntervals() {
        XCTAssertEqual(BluesChord.tonic.semitones, 0)
        XCTAssertEqual(BluesChord.subdominant.semitones, 5)
        XCTAssertEqual(BluesChord.dominant.semitones, 7)
    }
    func render(_ synth: SynthRenderer, count: Int) -> [Float] {
        var output = [Float]()
        for frame in 0..<count {
            if frame % 128 == 0 { synth.prepareBuffer() }
            output.append(synth.sample())
        }
        return output
    }
    func testAudioIsSilentUntilStartedAndProducesFiniteBoundedSound() {
        let controls = AudioControls()
        let synth = SynthRenderer(sampleRate: 48000, controls: controls)
        XCTAssertTrue(render(synth, count: 512).allSatisfy { $0 == 0 })
        controls.setPlaying(true)
        controls.noteOn(69)
        let output = render(synth, count: 24000)
        XCTAssertTrue(output.allSatisfy { $0.isFinite && abs($0) <= 1 })
        XCTAssertGreaterThan(output.map { abs($0) }.max()!, 0.1)
    }
    func testNoteReleaseAndStopDoNotLeaveStuckVoice() {
        let controls = AudioControls()
        controls.configure(timbre: 0)
        controls.setPlaying(true)
        let synth = SynthRenderer(sampleRate: 48000, controls: controls)
        controls.noteOn(64)
        XCTAssertGreaterThan(render(synth, count: 4800).map { abs($0) }.max()!, 0.05)
        controls.noteOff()
        let tail = render(synth, count: 48000).suffix(1000)
        XCTAssertLessThan(tail.map { abs($0) }.max()!, 0.0001)
        controls.setPlaying(false)
        _ = render(synth, count: 4096)
        XCTAssertTrue(render(synth, count: 1024).allSatisfy { $0 == 0 })
    }
}
