import XCTest
@testable import MusicCore

final class MelodicLoopTests: XCTestCase {
    func testEventCaptureTrimsFutureNotesAndKeepsOriginalPitchForReharmonizing() {
        let bank = MelodicLoopBank(sampleRate:8000)
        var state = MelodicFrame(); state.first = 128 | 60 | (100 << 8) | (1 << 16)
        bank.beginCapture()
        for i in 0..<800 {
            if i == 400 { state.first = 128 | 67 | (100 << 8) | (2 << 16) }
            bank.append(state)
        }
        bank.finishCapture(length:400); bank.commit(track:0)
        let saved = bank.snapshot()
        XCTAssertEqual(saved[0]?.events.count,1)
        XCTAssertEqual((saved[0]?.events.first?.state.first ?? 0) & 127,60)
        XCTAssertEqual(saved[0]?.duration,0.05)
        XCTAssertTrue(bank.hasEvents(track:0))
        bank.delete(track:0); XCTAssertFalse(bank.hasEvents(track:0))
    }
    /// Event ownership: a sustained recorded note keeps the harmony of its own
    /// note-on across a chord boundary; the next note-on takes the new harmony.
    /// The recorded tape itself still stores the original performed pitch.
    func testSustainedRecordedEventKeepsItsHarmonyAndTheNextEventTakesTheNewOne() {
        let bank = MelodicLoopBank(sampleRate:8000)
        var state = MelodicFrame(); state.first = 128 | 60 | (100 << 8) | (1 << 16)
        bank.beginCapture()
        for i in 0..<800 {
            if i == 400 { state.first = 128 | 60 | (100 << 8) | (2 << 16) }
            bank.append(state)
        }
        bank.finishCapture(length:800); bank.commit(track:0)
        _ = bank.sample(track:0,position:0,length:800,harmony:HarmonyChord(root:60,minor:false))
        XCTAssertEqual(bank.renderedNote(track:0,voice:0),60)
        for position in 1...399 {
            _ = bank.sample(track:0,position:position,length:800,harmony:HarmonyChord(root:62,minor:false))
            XCTAssertEqual(bank.renderedNote(track:0,voice:0),60,
                           "A sounding event owns the harmony chosen at its own note-on")
        }
        _ = bank.sample(track:0,position:400,length:800,harmony:HarmonyChord(root:62,minor:false))
        XCTAssertEqual(bank.renderedNote(track:0,voice:0),62,"The next note-on adopts the new harmony")
        XCTAssertEqual((bank.snapshot()[0]?.events[0].state.first ?? 0) & 127,60)
    }
    func testRestoreResamplesEventTimesAndRejectsUnsortedDataWithoutLosingTape() {
        let bank = MelodicLoopBank(sampleRate:16000)
        var state = MelodicFrame(); state.first = 128 | 64 | (100 << 8) | (1 << 16)
        let valid = MelodicLoopSnapshot(duration:0.1,events:[.init(time:0,state:state),.init(time:0.05,state:MelodicFrame())])
        XCTAssertTrue(bank.restore([valid,nil,nil,nil]))
        _ = bank.sample(track:0,position:799,length:1600,harmony:nil)
        XCTAssertEqual(bank.renderedNote(track:0,voice:0),64)
        _ = bank.sample(track:0,position:800,length:1600,harmony:nil)
        XCTAssertFalse(bank.renderedGate(track:0,voice:0))
        let bad = MelodicLoopSnapshot(duration:0.1,events:[.init(time:0.09,state:state),.init(time:0.01,state:state)])
        XCTAssertFalse(bank.restore([bad,nil,nil,nil]))
        XCTAssertTrue(bank.hasEvents(track:0))
    }
    func testResetRecordedPlaybackCannotLeakPreviousEcho() {
        let renderer = SynthRenderer(sampleRate:8000,controls:AudioControls())
        var state = MelodicFrame(); state.first = 128 | 60 | (100 << 8) | (1 << 16)
        state.patch.echo = 1
        renderer.prepareRecordedFrame(state,harmony:nil)
        for _ in 0..<4000 { _ = renderer.sample() }
        renderer.resetRecordedPlayback()
        renderer.prepareRecordedFrame(MelodicFrame(),harmony:nil)
        for _ in 0..<4000 {
            XCTAssertEqual(renderer.sample(),0)
            XCTAssertEqual(renderer.rightSample,0)
        }
    }
    func testRestoreRejectsGatedNotesOutsideSynthRange() {
        var state = MelodicFrame(); state.first = 128 | 127 | (100 << 8) | (1 << 16)
        let invalid = MelodicLoopSnapshot(duration:0.1,events:[.init(time:0,state:state)])
        XCTAssertFalse(MelodicLoopBank.valid([invalid,nil,nil,nil]))
    }
    func testShortRepeatedEventLoopStaysFiniteThroughManyTailReuses() {
        let bank = MelodicLoopBank(sampleRate:8000)
        var state = MelodicFrame(); state.first = 128 | 60 | (100 << 8) | (1 << 16)
        state.patch.release = 1; state.patch.echo = 0.7
        bank.beginCapture()
        for _ in 0..<160 { bank.append(state) }
        bank.finishCapture(length:160); bank.commit(track:0)
        var energy = 0.0
        for frame in 0..<16000 {
            let output = bank.sample(track:0,position:frame%160,length:160,harmony:nil)
            XCTAssertTrue(output.0.isFinite && output.1.isFinite)
            XCTAssertLessThan(abs(output.0),4.3)
            energy += Double(output.0*output.0)
        }
        XCTAssertGreaterThan(energy,0.01)
    }
}
