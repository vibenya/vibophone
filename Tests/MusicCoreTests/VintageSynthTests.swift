import XCTest
@testable import MusicCore

final class VintageSynthTests: XCTestCase {
    private let rate = 48000.0
    private func render(_ patch: SynthPatch, notes: [Int] = [57], seconds: Double = 0.4) -> [Double] {
        let controls = AudioControls()
        controls.setSynthPatch(patch)
        controls.setPlaying(true)
        for (voice, note) in notes.enumerated() { controls.noteOn(note, voice: voice) }
        let synth = SynthRenderer(sampleRate: rate, controls: controls)
        return (0..<Int(rate * seconds)).map { frame in
            if frame % 128 == 0 { synth.prepareBuffer() }
            return Double(synth.sample())
        }
    }
    private func rms(_ values: ArraySlice<Double>) -> Double {
        sqrt(values.reduce(0) { $0 + $1 * $1 } / Double(values.count))
    }
    private func amplitude(_ values: [Double], frequency: Double) -> Double {
        var real = 0.0, imaginary = 0.0
        for (i, value) in values.enumerated() {
            let phase = 2 * Double.pi * frequency * Double(i) / rate
            real += value * cos(phase); imaginary += value * sin(phase)
        }
        return 2 * hypot(real, imaginary) / Double(values.count)
    }
    func testPatchRoundTripAndInvalidValuesAreSafe() throws {
        var patch = SynthPatch()
        patch.cutoff = .nan; patch.attack = -10; patch.resonance = 8
        let safe = patch.sanitized
        XCTAssertTrue(safe.cutoff.isFinite)
        XCTAssertEqual(safe.attack, 0); XCTAssertEqual(safe.resonance, 1)
        XCTAssertEqual(try JSONDecoder().decode(SynthPatch.self, from: JSONEncoder().encode(safe)), safe)
        let mailbox = SynthPatchMailbox()
        mailbox.store(safe)
        let restored = mailbox.load(fallback: SynthPatch())
        XCTAssertEqual(restored.cutoff, safe.cutoff, accuracy: 1 / 255.0)
    }
    func testThreeAnalogVoicesKeepPlayedFundamentals() {
        var patch = SynthPatch(); patch.detune = 0; patch.modulation = 0
        let output = render(patch, notes: [57, 64, 70])
        for midi in [57, 64, 70] {
            XCTAssertGreaterThan(amplitude(output, frequency: 440 * pow(2, Double(midi - 69) / 12)), 0.014)
        }
        XCTAssertTrue(output.allSatisfy { $0.isFinite && abs($0) <= 0.85 })
    }
    func testFilterAudiblySuppressesHighHarmonics() {
        var patch = SynthPatch(); patch.waveform = 0.5; patch.detune = 0
        patch.resonance = 0; patch.filterEnvelope = 0; patch.modulation = 0; patch.echo = 0
        patch.cutoff = 0.95
        let bright = render(patch)
        patch.cutoff = 0.18
        let dark = render(patch)
        XCTAssertGreaterThan(amplitude(bright, frequency: 220 * 5), amplitude(dark, frequency: 220 * 5) * 3)
        XCTAssertGreaterThan(rms(bright.suffix(9600)), rms(dark.suffix(9600)))
    }
    func testAttackAndReleaseAreIndependentAudibleControls() {
        var patch = SynthPatch(); patch.attack = 0
        let quick = render(patch)
        patch.attack = 1
        let slow = render(patch)
        XCTAssertGreaterThan(rms(quick[1000..<3000]), rms(slow[1000..<3000]) * 3)
        func tail(_ release: Double) -> Double {
            var p = SynthPatch(); p.release = release; p.echo = 0
            let controls = AudioControls()
            controls.setSynthPatch(p); controls.setPlaying(true); controls.noteOn(57)
            let synth = SynthRenderer(sampleRate: rate, controls: controls)
            synth.prepareBuffer()
            for _ in 0..<24000 { _ = synth.sample() }
            controls.noteOff(); synth.prepareBuffer()
            for _ in 0..<12000 { _ = synth.sample() }
            var energy = 0.0
            for _ in 0..<2000 { let s = Double(synth.sample()); energy += s * s }
            return energy
        }
        XCTAssertGreaterThan(tail(0.9), tail(0) * 20 + 0.0001)
    }
    func testWaveformDetuneDriveAndModulationChangeSound() {
        var patch = SynthPatch(); patch.waveform = 0; patch.modulation = 0; patch.detune = 0
        let reference = render(patch)
        for field in [\SynthPatch.waveform, \.detune, \.drive, \.modulation] {
            var edited = patch; edited[keyPath: field] = 1
            let changed = render(edited)
            let difference = zip(reference, changed).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(reference.count)
            XCTAssertGreaterThan(difference, 0.004)
        }
    }
    func testExtremePatchesRemainBoundedAndInterruptionSilencesAllVoices() {
        for rate in [8000.0, 44100, 48000, 96000] {
            let c = AudioControls()
            var p = SynthPatch(); p.cutoff = 1; p.resonance = 1; p.drive = 1
            p.modulation = 1; p.filterEnvelope = 1; p.detune = 1
            c.setSynthPatch(p); c.setPlaying(true)
            for (voice, note) in [24, 69, 100].enumerated() { c.noteOn(note, voice: voice) }
            let synth = SynthRenderer(sampleRate: rate, controls: c)
            synth.prepareBuffer()
            for _ in 0..<Int(rate * 0.25) {
                XCTAssertTrue(synth.sample().isFinite)
                XCTAssertLessThanOrEqual(abs(synth.rightSample), 0.85)
            }
            c.setPlaying(false); synth.prepareBuffer()
            for _ in 0..<4000 { _ = synth.sample() }
            XCTAssertEqual(synth.sample(), 0); XCTAssertEqual(synth.rightSample, 0)
        }
    }
    func testDrivenOscillatorsDoNotConsumeHeadroomWithDC() {
        var patch = SynthPatch(); patch.drive = 1; patch.resonance = 1
        let samples = render(patch, notes: [57, 64, 70], seconds: 1.5).suffix(48000)
        let mean = samples.reduce(0, +) / Double(samples.count)
        XCTAssertLessThan(abs(mean), 0.002)
    }
    func testConcurrentPatchPublicationNeverMixesControlGroups() {
        let fields: [WritableKeyPath<SynthPatch, Double>] = [\.waveform, \.detune, \.sub, \.cutoff,
            \.resonance, \.drive, \.attack, \.decay, \.sustain, \.release, \.filterEnvelope,
            \.modulationRate, \.modulation, \.echo]
        var first = SynthPatch(), second = SynthPatch()
        for field in fields { first[keyPath: field] = 0; second[keyPath: field] = 1 }
        let a = first, b = second, mailbox = SynthPatchMailbox()
        mailbox.store(a)
        let done = expectation(description: "Single UI writer completed")
        DispatchQueue.global().async {
            for i in 0..<5000 { mailbox.store(i % 2 == 0 ? a : b) }
            done.fulfill()
        }
        for _ in 0..<5000 {
            let snapshot = mailbox.load(fallback: a)
            XCTAssertTrue(snapshot == a || snapshot == b)
        }
        wait(for: [done], timeout: 3)
    }


    func testLegacyPatchAndMalletTransient() throws {
        let original = SynthPatch.study
        let data = try JSONEncoder().encode(original)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Double])
        fields.removeValue(forKey: "mallet")
        let legacy = try JSONDecoder().decode(SynthPatch.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertEqual(legacy, original)
        var patch = original
        patch.mallet = 1
        patch.cutoff = 0.9
        patch.drive = 0
        patch.sustain = 1
        let sound = render(patch, seconds: 0.8)
        let attack = amplitude(Array(sound[960..<5760]), frequency: 880)
        let late = amplitude(Array(sound.suffix(4800)), frequency: 880)
        XCTAssertGreaterThan(attack, 0.002)
        XCTAssertGreaterThan(attack, 5 * late)
    }
}
