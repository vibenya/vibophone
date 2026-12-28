import XCTest
@testable import MusicCore

final class RegisterPitchTests: XCTestCase {
    func testRegisterPitchAppliesEachBandExactlyAndClampsSafely() {
        for note in 57...69 {
            let pitches = (-1...1).map { RegisterPitch(note:note,octave:$0) }
            XCTAssertEqual(pitches.map(\.octave),[-1,0,1])
            XCTAssertEqual(pitches.map(\.midi),[note-12,note,note+12])
            XCTAssertTrue(pitches.allSatisfy { (24...96).contains($0.midi) })
        }
        XCTAssertEqual(RegisterPitch(note:33,octave:-1,preset:false).midi,24,
                       "UI must report the actual lower audio pitch instead of a silently clipped MIDI21")
        XCTAssertEqual(RegisterPitch(note:200,octave:50,preset:false).midi,96)
        XCTAssertEqual(RegisterPitch(note:Int.min,octave:Int.min,preset:false).midi,24)
    }

    func testChordOctaveInversionsPreserveEachToneAndContactOwnership() {
        let input = [69,73,76]
        let folded = RegisterPitch.foldedChord(input,tonic:57)
        XCTAssertEqual(folded,[69,61,64])
        XCTAssertEqual(folded[0],69,"Top tonic root must stay where its owning finger placed it")
        XCTAssertEqual(input.map { $0%12 },folded.map { $0%12 })
        for mode in MusicalMode.allCases {
            for harmony in HarmonyFunction.allCases {
                let notes = mode.chordNotes(tonic:57,harmony:harmony,voices:3)
                let result = RegisterPitch.foldedChord(notes,tonic:57)
                XCTAssertEqual(notes.map { $0%12 },result.map { $0%12 })
                XCTAssertTrue(result.allSatisfy { (57...69).contains($0) })
                XCTAssertEqual(Set(result).count,3)
            }
        }
    }

    func testRenderedFundamentalMatchesAppliedMIDIAcrossThreeRegistersAndLowBoundary() {
        let rate = 48000.0
        let applied = [-1,0,1].map { RegisterPitch(note:57,octave:$0) } +
            [RegisterPitch(note:33,octave:-1,preset:false)]
        for pitch in applied {
            let controls = AudioControls()
            controls.configure(timbre: 0)
            controls.setPlaying(true)
            controls.noteOn(pitch.midi)
            let renderer = SynthRenderer(sampleRate:rate,controls:controls)
            for frame in 0..<24000 {
                if frame%128 == 0 { renderer.prepareBuffer() }; _ = renderer.sample()
            }
            let samples = (0..<48000).map { frame -> Double in
                if frame%128 == 0 { renderer.prepareBuffer() }; return Double(renderer.sample())
            }
            func amplitude(_ midi: Int) -> Double {
                let frequency = 440*pow(2,Double(midi-69)/12)
                var real = 0.0, imaginary = 0.0
                for (index,sample) in samples.enumerated() {
                    let phase = Double(index)*2*Double.pi*frequency/rate
                    real += sample*cos(phase); imaginary += sample*sin(phase)
                }
                return 2*hypot(real,imaginary)/Double(samples.count)
            }
            let actual = amplitude(pitch.midi)
            XCTAssertGreaterThan(actual,0.01,"Rendered fundamental for displayed MIDI\(pitch.midi)")
            XCTAssertGreaterThan(actual,amplitude(pitch.midi-1)*4)
        }
    }
}
