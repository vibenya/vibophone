import XCTest
@testable import MusicCore

/// The arpeggiator used to be a small patch variation of the pad. It is now its
/// own voice: a short plucky articulation with a four-step figure, its own
/// filter behaviour and a drier balance, while the pad keeps its width.
final class HarmonyVoiceTests: XCTestCase {
    private let rate = 48000.0
    private let chord = HarmonyChord(root:57,minor:false)

    private func render(_ style: HarmonySound, seconds: Double, patch: SynthPatch? = nil) -> [Double] {
        let synth = HarmonySynth(sampleRate:rate)
        if let patch { synth.setPatch(patch,style:style) }
        var samples: [Double] = []
        samples.reserveCapacity(Int(rate*seconds))
        var remaining = Int(rate*seconds)
        while remaining > 0 {
            synth.prepareBuffer()
            for _ in 0..<min(128,remaining) {
                synth.setChord(chord,audible:true,style:style)
                samples.append(Double(synth.sample()))
            }
            remaining -= 128
        }
        return samples
    }
    /// Root-mean-square in 10 ms windows: the shape of the sound over time.
    private func envelope(_ samples: [Double]) -> [Double] {
        let window = Int(rate*0.01)
        return stride(from:0,to:samples.count-window,by:window).map { start in
            (samples[start..<start+window].reduce(0) { $0+$1*$1 }/Double(window)).squareRoot()
        }
    }
    private func amplitude(_ midi: Int, _ samples: ArraySlice<Double>) -> Double {
        let frequency = 440*pow(2,Double(midi-69)/12)
        var real = 0.0, imaginary = 0.0
        for (offset,sample) in samples.enumerated() {
            let phase = Double(offset)*2*Double.pi*frequency/rate
            real += sample*cos(phase); imaginary += sample*sin(phase)
        }
        return 2*hypot(real,imaginary)/Double(samples.count)
    }

    func testArpeggioIsAPluckedRhythmWhereThePadIsHeld() {
        let padShape = envelope(render(.pad,seconds:2))
        let arpShape = envelope(render(.arpeggio,seconds:2))
        let padPeak = padShape.max() ?? 0, arpPeak = arpShape.max() ?? 0
        XCTAssertGreaterThan(padPeak,0.001); XCTAssertGreaterThan(arpPeak,0.001)
        // How far the sound falls between its loudest and quietest moment.
        let padFloor = (padShape.dropFirst(60).min() ?? 0)/padPeak
        let arpFloor = (arpShape.dropFirst(30).min() ?? 1)/arpPeak
        XCTAssertLessThan(arpFloor,0.2,"The arpeggio breathes between steps")
        XCTAssertGreaterThan(padFloor,arpFloor*3,"The pad is a held sound, the arpeggio is not")
        // 240 ms steps: about eight onsets in two seconds.
        var onsets = 0
        for index in arpShape.indices.dropFirst(1) where
            arpShape[index] > arpPeak*0.45 && arpShape[index-1] <= arpPeak*0.45 { onsets += 1 }
        XCTAssertGreaterThanOrEqual(onsets,6)
        XCTAssertLessThanOrEqual(onsets,12)
    }

    func testArpeggioPlaysAFourStepFigureThatReachesTheOctave() {
        let samples = render(.arpeggio,seconds:2.2)
        let window = samples.suffix(Int(rate*1.5))
        for step in 0...3 {
            XCTAssertGreaterThan(amplitude(chord.note(at:step),window),0.0002,
                                 "Step \(step) of the figure must be audible")
        }
        // The fourth step is the octave: playful, and still only the chord the
        // player chose. A held pad states three tones, this figure states four.
        XCTAssertEqual(chord.note(at:3),chord.root+12)
    }

    func testArpeggioIsBrighterAndDrierThanThePad() {
        let pad = render(.pad,seconds:2), arp = render(.arpeggio,seconds:2)
        /// Crude spectral tilt: energy above the fundamental against the total.
        func brightness(_ samples: [Double]) -> Double {
            var high = 0.0, total = 0.0, previous = 0.0
            for sample in samples.suffix(Int(rate*1.5)) {
                high += (sample-previous)*(sample-previous); total += sample*sample; previous = sample
            }
            return high/max(1e-12,total)
        }
        XCTAssertGreaterThan(brightness(arp),brightness(pad)*1.2,
                             "The plucky voice keeps more harmonic content")
        XCTAssertNotEqual(SynthPatch.harmonyArpeggio,SynthPatch.harmonyPad)
        XCTAssertLessThan(SynthPatch.harmonyArpeggio.decay,SynthPatch.harmonyPad.decay)
        XCTAssertLessThan(SynthPatch.harmonyArpeggio.sustain,SynthPatch.harmonyPad.sustain*0.4)
        XCTAssertGreaterThan(SynthPatch.harmonyArpeggio.filterEnvelope,SynthPatch.harmonyPad.filterEnvelope*3)
    }

    func testBothVoicesStayFiniteAndInsideHeadroom() {
        for style in HarmonySound.allCases {
            let samples = render(style,seconds:3)
            XCTAssertTrue(samples.allSatisfy(\.isFinite),"\(style) produced non-finite audio")
            let peak = samples.map(abs).max() ?? 0
            XCTAssertGreaterThan(peak,0.002,"\(style) must actually sound")
            XCTAssertLessThan(peak,0.9,"\(style) must leave headroom for the melody and the loops")
        }
    }

    func testEditingAHarmonyPatchChangesTheSoundButNeverTheNotes() {
        var dark = SynthPatch.harmonyArpeggio
        dark.cutoff = 0.05; dark.resonance = 0
        let normal = render(.arpeggio,seconds:1.4)
        let quiet = render(.arpeggio,seconds:1.4,patch:dark)
        let normalPeak = normal.map(abs).max() ?? 0, quietPeak = quiet.map(abs).max() ?? 0
        XCTAssertLessThan(quietPeak,normalPeak,"A closed filter must actually be heard")
        XCTAssertTrue(quiet.allSatisfy(\.isFinite))
        // The chord itself is untouched by sound design.
        let window = quiet.suffix(Int(rate*1))
        XCTAssertGreaterThan(amplitude(chord.root,window),0)
    }

    func testDefaultArpeggioKeepsAudibleBodyAlongsideHeldPad() {
        let pad = render(.pad,seconds:3).dropFirst(24000)
        let arp = render(.arpeggio,seconds:3).dropFirst(24000)
        func rms(_ samples:ArraySlice<Double>) -> Double {
            sqrt(samples.reduce(0) { $0+$1*$1 }/Double(samples.count))
        }
        // A short single voice needs modest level calibration beside three
        // held voices. Keep its silence, accents and envelope, not compression.
        XCTAssertGreaterThan(rms(arp),rms(pad)*0.30)
        XCTAssertLessThan(rms(arp),rms(pad)*0.65)
        XCTAssertLessThan(arp.map(abs).max() ?? 1,0.25)
    }
}
