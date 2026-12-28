import XCTest
@testable import MusicCore

/// A live note owns the pitch and harmony interpretation chosen at its note-on.
/// Moving the finger revises that note; changing the chord does not.
final class LegatoHarmonyOwnershipTests: XCTestCase {
    private let rate = 48000.0

    /// Fast attack onto a low sustain, so an unwanted retrigger is loud and obvious.
    private func pluckPatch() -> SynthPatch {
        var patch = SynthPatch()
        patch.attack = 0; patch.decay = 0.12; patch.sustain = 0.16; patch.release = 0.2
        patch.echo = 0; patch.modulation = 0; patch.filterEnvelope = 0
        return patch
    }
    private func makeRenderer(_ controls: AudioControls, patch: SynthPatch) -> SynthRenderer {
        controls.configure(timbre: 350)
        controls.setPlaying(true)
        controls.setSynthPatch(patch)
        return SynthRenderer(sampleRate:rate,controls:controls)
    }
    /// Peak of the next `seconds`, rendering in realistic 128-frame buffers.
    @discardableResult private func render(_ renderer: SynthRenderer, seconds: Double,
                                           harmony: HarmonyChord?? = nil,
                                           into samples: inout [Double]) -> Double {
        var peak = 0.0
        var remaining = Int(rate*seconds)
        while remaining > 0 {
            renderer.prepareBuffer()
            for _ in 0..<min(128,remaining) {
                if let harmony { renderer.setHarmony(harmony) }
                let value = Double(renderer.sample())
                samples.append(value); peak = max(peak,abs(value))
            }
            remaining -= 128
        }
        return peak
    }
    /// Amplitude of one frequency inside a window of rendered samples.
    private func amplitude(_ midi: Int, _ samples: ArraySlice<Double>) -> Double {
        let frequency = 440*pow(2,Double(midi-69)/12)
        var real = 0.0, imaginary = 0.0
        for (offset,sample) in samples.enumerated() {
            let phase = Double(offset)*2*Double.pi*frequency/rate
            real += sample*cos(phase); imaginary += sample*sin(phase)
        }
        return 2*hypot(real,imaginary)/Double(samples.count)
    }

    func testLegatoRevisesPitchWithoutRestartingTheAmplitudeEnvelope() {
        let controls = AudioControls()
        let renderer = makeRenderer(controls,patch:pluckPatch())
        var samples: [Double] = []
        controls.noteOn(57,velocity:1,voice:0,newContact:true)
        _ = render(renderer,seconds:0.5,into:&samples)
        samples.removeAll()
        let sustained = render(renderer,seconds:0.1,into:&samples)

        samples.removeAll()
        controls.legatoNote(60,voice:0)
        let afterLegato = render(renderer,seconds:0.1,into:&samples)
        XCTAssertLessThan(afterLegato,sustained*1.6,"Legato must not restart the attack")

        samples.removeAll()
        controls.noteOn(64,velocity:1,voice:0)
        let afterNoteOn = render(renderer,seconds:0.1,into:&samples)
        XCTAssertGreaterThan(afterNoteOn,sustained*2.5,"A real note-on still attacks")
    }

    func testLegatoGlidesInThePitchDomainAndArrivesWithinSixtyMilliseconds() {
        let controls = AudioControls()
        var patch = SynthPatch()
        patch.echo = 0; patch.modulation = 0; patch.filterEnvelope = 0; patch.sustain = 1; patch.attack = 0
        let renderer = makeRenderer(controls,patch:patch)
        var samples: [Double] = []
        controls.noteOn(57,velocity:1,voice:0,newContact:true)
        _ = render(renderer,seconds:0.4,into:&samples)

        samples.removeAll()
        controls.legatoNote(64,voice:0)
        _ = render(renderer,seconds:0.2,into:&samples)
        let start = samples.prefix(Int(rate*0.004))
        let settled = samples.suffix(Int(rate*0.08))
        XCTAssertGreaterThan(amplitude(57,start),amplitude(64,start),
                             "The first milliseconds are still nearer the old pitch")
        XCTAssertGreaterThan(amplitude(64,settled),amplitude(57,settled)*4,
                             "Within 60 ms the new pitch has arrived")
    }

    func testHarmonyChangeDoesNotRetuneRetriggerOrTrillAHeldNote() {
        let controls = AudioControls()
        let renderer = makeRenderer(controls,patch:pluckPatch())
        let cMajor = HarmonyChord(root:60,minor:false), dMajor = HarmonyChord(root:62,minor:false)
        var samples: [Double] = []
        controls.noteOn(60,velocity:1,voice:0,newContact:true)
        renderer.prepareBuffer(); renderer.setHarmony(cMajor)
        _ = render(renderer,seconds:0.4,harmony:.some(cMajor),into:&samples)
        XCTAssertEqual(renderer.latchedNote(voice:0),60)

        samples.removeAll()
        let steady = render(renderer,seconds:0.1,harmony:.some(cMajor),into:&samples)
        // The chord now moves under a note that is still sounding.
        samples.removeAll()
        let disturbed = render(renderer,seconds:0.3,harmony:.some(dMajor),into:&samples)
        XCTAssertEqual(renderer.latchedNote(voice:0),60,"The held note keeps the harmony it was born under")
        XCTAssertLessThan(disturbed,steady*1.4,"No spurious attack when the chord changes")
        let window = samples.suffix(Int(rate*0.1))
        XCTAssertGreaterThan(amplitude(60,window),amplitude(62,window)*4,"The held pitch did not move")

        // The next note-on adopts the harmony that is now current.
        controls.noteOff(voice:0)
        samples.removeAll(); _ = render(renderer,seconds:0.3,harmony:.some(dMajor),into:&samples)
        controls.noteOn(60,velocity:1,voice:0,newContact:true)
        samples.removeAll(); _ = render(renderer,seconds:0.2,harmony:.some(dMajor),into:&samples)
        XCTAssertEqual(renderer.latchedNote(voice:0),62)
    }

    /// Near-simultaneous note-on and chord change: the note takes the chord that
    /// is actually current at the first frame it is rendered, once, and keeps it.
    func testNoteOnArrivingWithAChordChangeLatchesOnceAndNeverOscillates() {
        let controls = AudioControls()
        let renderer = makeRenderer(controls,patch:pluckPatch())
        let cMajor = HarmonyChord(root:60,minor:false), dMajor = HarmonyChord(root:62,minor:false)
        var samples: [Double] = []
        renderer.prepareBuffer(); renderer.setHarmony(cMajor)
        _ = render(renderer,seconds:0.05,harmony:.some(cMajor),into:&samples)
        // Both arrive before the same buffer is rendered.
        controls.noteOn(60,velocity:1,voice:0,newContact:true)
        renderer.prepareBuffer(); renderer.setHarmony(dMajor)
        XCTAssertEqual(renderer.latchedNote(voice:0),62,"Latched at the first rendered frame")

        // Now thrash the chord every single frame while the note is held.
        samples.removeAll()
        var latched: Set<Int> = []
        var chords = [cMajor,dMajor,HarmonyChord(root:65,minor:false),HarmonyChord(root:57,minor:true)]
        var index = 0
        var remaining = Int(rate*0.3)
        var peak = 0.0
        while remaining > 0 {
            renderer.prepareBuffer()
            for _ in 0..<min(128,remaining) {
                renderer.setHarmony(chords[index % chords.count]); index += 1
                let value = Double(renderer.sample()); samples.append(value); peak = max(peak,abs(value))
                latched.insert(renderer.latchedNote(voice:0))
            }
            remaining -= 128
        }
        XCTAssertEqual(latched,[62],"A sounding note is never re-latched, however fast the chord moves")
        let window = samples.suffix(Int(rate*0.1))
        XCTAssertGreaterThan(amplitude(62,window),amplitude(60,window)*4)
        XCTAssertTrue(samples.allSatisfy(\.isFinite))
        chords.removeAll()
    }

    func testReleasedNoteKeepsItsHarmonyAndAResetClearsEveryLatch() {
        let controls = AudioControls()
        let renderer = makeRenderer(controls,patch:pluckPatch())
        let cMajor = HarmonyChord(root:60,minor:false), dMajor = HarmonyChord(root:62,minor:false)
        var samples: [Double] = []
        controls.noteOn(60,velocity:1,voice:0,newContact:true)
        renderer.prepareBuffer(); renderer.setHarmony(cMajor)
        _ = render(renderer,seconds:0.1,harmony:.some(cMajor),into:&samples)
        controls.noteOff(voice:0)
        _ = render(renderer,seconds:0.1,harmony:.some(dMajor),into:&samples)
        XCTAssertEqual(renderer.latchedNote(voice:0),60,"A release continues under the harmony it was released in")
        renderer.resetRecordedPlayback()
        XCTAssertEqual(renderer.latchedNote(voice:0),60,"Reset clears the latch, not the reported word")
        var state = MelodicFrame(); state.first = 128 | 60 | (100 << 8) | (7 << 16)
        renderer.prepareRecordedFrame(state,harmony:dMajor)
        XCTAssertEqual(renderer.latchedNote(voice:0),62,"A fresh event after a reset takes the current harmony")
    }
}
