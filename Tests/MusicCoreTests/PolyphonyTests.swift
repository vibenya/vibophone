import XCTest
@testable import MusicCore

final class PolyphonyTests: XCTestCase {
    let rate = 48000.0
    func render(_ synth: SynthRenderer, _ frames: Int = 24000) -> [Double] {
        (0..<frames).map { i in
            if i % 128 == 0 { synth.prepareBuffer() }
            return Double(synth.sample())
        }
    }
    func amplitude(_ samples: [Double], midi: Int) -> Double {
        let f = 440 * pow(2, Double(midi - 69) / 12)
        var re = 0.0, im = 0.0
        for (i, sample) in samples.enumerated() {
            let phase = Double(i) * 2 * .pi * f / rate
            re += sample * cos(phase); im += sample * sin(phase)
        }
        return 2 * hypot(re, im) / Double(samples.count)
    }
    func testThreeTouchesProduceThreeSimultaneousFundamentals() {
        let controls = AudioControls()
        controls.configure(timbre: 0)
        controls.setPlaying(true)
        let synth = SynthRenderer(sampleRate: rate, controls: controls)
        for (voice, midi) in [57, 64, 70].enumerated() { controls.noteOn(midi, voice: voice) }
        let output = render(synth)
        for midi in [57, 64, 70] { XCTAssertGreaterThan(amplitude(output, midi: midi), 0.02) }
        XCTAssertTrue(output.allSatisfy { $0.isFinite && abs($0) <= 1 })
    }
    func testReleasingOneFingerDoesNotReleaseTheOthers() {
        let controls = AudioControls()
        controls.configure(timbre: 0)
        controls.setPlaying(true)
        let synth = SynthRenderer(sampleRate: rate, controls: controls)
        controls.noteOn(57, voice: 0); controls.noteOn(64, voice: 1)
        _ = render(synth)
        controls.noteOff(voice: 0)
        _ = render(synth, 48000)
        let after = render(synth)
        XCTAssertGreaterThan(amplitude(after, midi: 64), 0.02)
        XCTAssertLessThan(amplitude(after, midi: 57), 0.003)
        controls.allNotesOff()
        _ = render(synth, 48000)
        XCTAssertLessThan(render(synth).map(abs).max()!, 0.0001)
    }
    func testInstrumentIsSilentUntilTouched() {
        let controls = AudioControls()
        controls.setPlaying(true)
        let synth = SynthRenderer(sampleRate: rate, controls: controls)
        XCTAssertTrue(render(synth).allSatisfy { $0 == 0 })
        controls.noteOn(57, voice: 1)
        XCTAssertGreaterThan(amplitude(render(synth), midi: 57), 0.02)
    }
    func testIndependentBendAndSoundColour() {
        let controls = AudioControls()
        controls.configure(timbre: 0)
        controls.setPlaying(true)
        let synth = SynthRenderer(sampleRate: rate, controls: controls)
        controls.noteOn(57, voice: 0); controls.noteOn(64, voice: 1)
        controls.bend(2, voice: 0)
        _ = render(synth)
        let chord = render(synth)
        XCTAssertGreaterThan(amplitude(chord, midi: 59), 0.02)
        XCTAssertGreaterThan(amplitude(chord, midi: 64), 0.02)
        func colour(_ value: Int) -> [Double] {
            let c = AudioControls()
            c.configure(timbre: value)
            c.setPlaying(true); c.noteOn(60)
            return render(SynthRenderer(sampleRate: rate, controls: c))
        }
        let difference = zip(colour(0), colour(1000)).reduce(0) { $0 + abs($1.0 - $1.1) } / 24000
        XCTAssertGreaterThan(difference, 0.01)
    }
}
