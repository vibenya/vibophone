import XCTest
@testable import MusicCore

final class HarmonyTranspositionTests: XCTestCase {
    func testLiveAndRecordedChromaticMelodyKeepEveryInterval() {
        let input = [60,61,62,64,65,67,69,71,72]
        for root in [60,62,65,67,69] {
            let shift = root > 66 ? root-72 : root-60
            for minor in [false,true] {
                let chord = HarmonyChord(root:root,minor:minor)
                let controls = AudioControls(); controls.setPlaying(true)
                let live = SynthRenderer(sampleRate:8000,controls:controls)
                let playback = SynthRenderer(sampleRate:8000,controls:AudioControls())
                for note in input {
                    controls.noteOn(note,newContact:true)
                    live.prepareBuffer(); live.setHarmony(chord)
                    playback.prepareRecordedFrame(live.melodicFrame,harmony:chord)
                    XCTAssertEqual(live.latchedNote(voice:0),note+shift)
                    XCTAssertEqual(playback.latchedNote(voice:0),note+shift)
                }
            }
        }
    }

    func testRecordedKeySurvivesSerializationAndCurrentKeyChange() throws {
        let controls = AudioControls(); controls.setPlaying(true)
        let live = SynthRenderer(sampleRate:8000,controls:controls)
        controls.noteOn(71,newContact:true) // second degree of A
        live.prepareBuffer(); live.setHarmony(HarmonyChord(root:62,minor:true),tonic:57)
        XCTAssertEqual(live.latchedNote(voice:0),76)
        let data = try JSONEncoder().encode(live.melodicFrame)
        let saved = try JSONDecoder().decode(MelodicFrame.self,from:data)
        let playback = SynthRenderer(sampleRate:8000,controls:AudioControls())
        playback.prepareRecordedFrame(saved,harmony:HarmonyChord(root:64,minor:false),tonic:62)
        XCTAssertEqual(playback.latchedNote(voice:0),66,"Recorded A maps to E, even with current base D")
        playback.prepareRecordedFrame(saved,harmony:nil,tonic:62)
        XCTAssertEqual(playback.latchedNote(voice:0),66,"Switching off must not retune a held event")
        playback.resetRecordedPlayback()
        playback.prepareRecordedFrame(saved,harmony:nil,tonic:62)
        XCTAssertEqual(playback.latchedNote(voice:0),71)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        old.removeValue(forKey:"harmonyTonic")
        let legacy = try JSONDecoder().decode(MelodicFrame.self,from:JSONSerialization.data(withJSONObject:old))
        playback.resetRecordedPlayback()
        playback.prepareRecordedFrame(legacy,harmony:HarmonyChord(root:64,minor:false),tonic:62)
        XCTAssertEqual(playback.latchedNote(voice:0),73,"Old takes use current key; missing metadata must not be invented")
    }

    func testLegatoRetainsOneOffsetWithoutCollapsingChromaticSteps() {
        let controls = AudioControls(); controls.setPlaying(true)
        let live = SynthRenderer(sampleRate:8000,controls:controls)
        controls.noteOn(60,newContact:true)
        live.prepareBuffer(); live.setHarmony(HarmonyChord(root:62,minor:false))
        controls.legatoNote(61)
        live.prepareBuffer(); live.setHarmony(HarmonyChord(root:67,minor:false))
        XCTAssertEqual(live.latchedNote(voice:0),63)
        controls.noteOn(61,newContact:true)
        live.prepareBuffer(); live.setHarmony(HarmonyChord(root:67,minor:false))
        XCTAssertEqual(live.latchedNote(voice:0),56)
    }
}
