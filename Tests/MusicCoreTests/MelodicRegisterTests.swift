import XCTest
@testable import MusicCore

final class MelodicRegisterTests: XCTestCase {
    func testRepeatedTapRaisesAndRestoresOctaveAndChangingRegisterStartsAtBase() {
        var selection = MelodicRegisterSelection()
        XCTAssertEqual(selection.index,1)
        selection.select(1)
        XCTAssertTrue(selection.upperOctave)
        XCTAssertEqual(selection.midi(note:57,tonic:57),69)
        XCTAssertEqual(selection.midi(note:71,tonic:57),83,"One degree beyond the octave passes through")
        selection.select(1)
        XCTAssertFalse(selection.upperOctave)
        selection.select(0)
        XCTAssertEqual(selection.midi(note:57,tonic:57),45)
        selection.select(0)
        XCTAssertEqual(selection.midi(note:57,tonic:57),57)
        selection.select(2)
        XCTAssertFalse(selection.upperOctave)
        XCTAssertEqual(selection.midi(note:57,tonic:57),69)
        selection.select(2)
        XCTAssertEqual(selection.midi(note:57,tonic:57),81)
    }

    func testEnteringFromHarmonySelectsBaseWithoutTogglingAndIgnoresInvalidIndex() {
        var selection = MelodicRegisterSelection()
        selection.select(1)
        selection.select(1,enteringFromHarmony:true)
        XCTAssertFalse(selection.upperOctave)
        selection.select(-1)
        selection.select(3)
        XCTAssertEqual(selection.index,1)
        XCTAssertFalse(selection.upperOctave)
    }

    func testEveryRegisterUsesTheMainPatchAndPreservesContactRecording() {
        for index in 0...2 {
            var selection = MelodicRegisterSelection()
            selection.select(index,enteringFromHarmony:true)
            var patch = SynthPatch(); patch.attack = 0.8; patch.cutoff = 0.21
            let controls = AudioControls(); controls.setSynthPatch(patch)
            controls.setPlaying(true)
            let renderer = SynthRenderer(sampleRate:8000,controls:controls)
            controls.noteOn(selection.midi(note:57,tonic:57),newContact:true)
            renderer.prepareBuffer(); renderer.setHarmony(nil)
            XCTAssertEqual(renderer.melodicFrame.patch.cutoff,patch.cutoff,accuracy:0.005)
            XCTAssertEqual(renderer.melodicFrame.patch.attack,patch.attack,accuracy:0.005)
            XCTAssertEqual(renderer.liveContactRevision,1)
            XCTAssertNil(renderer.melodicFrame.bassPatch,"New frames never record a separate bass patch")
        }
    }
    func testLegacyFrameLoadsButItsExtraBassPatchAndPluckBitDoNotChooseAnotherSynth() throws {
        var frame = MelodicFrame()
        frame.first = UInt64(45 | 128 | (90 << 8) | (1 << 16))
        var alternate = SynthPatch(); alternate.attack = 1; alternate.cutoff = 0
        frame.bassPatch = alternate
        frame.first |= 1 << 15 // The retired v3 articulation flag.
        let data = try JSONEncoder().encode(frame)
        let restored = try JSONDecoder().decode(MelodicFrame.self,from:data)
        XCTAssertEqual(restored,frame,"Legacy event metadata survives decoding")
        let old = SynthRenderer(sampleRate:8000,controls:AudioControls())
        old.prepareRecordedFrame(restored,harmony:nil)
        frame.bassPatch = nil; frame.first &= ~UInt64(1 << 15)
        let plain = SynthRenderer(sampleRate:8000,controls:AudioControls())
        plain.prepareRecordedFrame(frame,harmony:nil)
        for _ in 0..<2000 {
            XCTAssertEqual(old.sample(),plain.sample(),accuracy:0.000001)
        }
    }

}
