import XCTest
@testable import MusicCore

final class PlaybackAlignmentTests: XCTestCase {
    private func frame(_ note:Int,_ revision:Int) -> MelodicFrame {
        var f = MelodicFrame(); f.first = UInt64(note | 128 | (100 << 8) | (revision << 16)); return f
    }
    private func bank(_ times:[Double]) -> MelodicLoopBank {
        let b = MelodicLoopBank(sampleRate:8000)
        var events = [MelodicEvent(time:0,state:MelodicFrame())]
        for (i,t) in times.enumerated() { events.append(.init(time:t,state:frame(60+i,i+1))) }
        XCTAssertTrue(b.restore([.init(duration:0.2,events:events),nil,nil,nil])); return b
    }
    func testEarlyPlaybackAttackKeepsTapeAndPeriodAndDoesNotRepeatAtOriginalTime() {
        let b = bank([0.108,0.16])
        for p in 0..<800 { _ = b.sample(track:0,position:p,length:1600,harmony:nil) }
        let attack = b.nextAttack(track:0,position:800,length:1600)
        XCTAssertEqual(attack.frames,64)
        b.advanceNextAttack(track:0,position:800,length:1600)
        _ = b.sample(track:0,position:800,length:1600,harmony:nil)
        XCTAssertEqual(b.renderedNote(track:0,voice:0),60)
        XCTAssertEqual(b.nextAttack(track:0,position:801,length:1600).frames,479)
        for p in 801..<1600 { _ = b.sample(track:0,position:p,length:1600,harmony:nil) }
        _ = b.sample(track:0,position:0,length:1600,harmony:nil)
        XCTAssertFalse(b.renderedGate(track:0,voice:0))
        XCTAssertEqual(b.nextAttack(track:0,position:1,length:1600).frames,863)
        XCTAssertEqual(b.snapshot()[0]?.events[1].time,0.108)
        XCTAssertEqual(b.snapshot()[0]?.duration,0.2)
    }
    func testRapidNotesWithinOnePartCannotBeAdvanced() {
        let b = bank([0.108,0.113])
        for p in 0..<800 { _ = b.sample(track:0,position:p,length:1600,harmony:nil) }
        XCTAssertLessThan(b.nextAttack(track:0,position:800,length:1600).spacing,96)
    }
    func testAlignmentOnlySelectsOtherPartsInsideWindowWithoutChaining() {
        let a = PlaybackEventAlignment(sampleRate:8000)
        let due = PlaybackAttack(frames:0,spacing:800)
        let close = PlaybackAttack(frames:64,spacing:800)
        XCTAssertEqual(a.advanceMask(lead:due,harmony:close),2)
        XCTAssertEqual(a.advanceMask(lead:due,harmony:close),0)
        let b = PlaybackEventAlignment(sampleRate:8000)
        XCTAssertEqual(b.advanceMask(lead:due,harmony:.init(frames:97,spacing:800)),0)
        XCTAssertEqual(b.advanceMask(lead:due,harmony:.init(frames:64,spacing:40)),0)
        XCTAssertEqual(b.advanceMask(lead:close,harmony:close),0)
    }
    func testEarlyHarmonyChangeSurvivesBufferUpdatesAndItsNextPeriodStaysOriginal() {
        let c = HarmonyChord(root:60,minor:false), d = HarmonyChord(root:62,minor:true)
        let h = HarmonyLoop(sampleRate:8000,initialChord:c)
        XCTAssertTrue(h.restore(.init(duration:0.2,events:[.init(time:0,chord:c),.init(time:0.108,chord:d)],muted:false,chord:c)))
        h.setPlaying(true); h.prepareBuffer()
        for _ in 0..<800 { _ = h.sample() }
        XCTAssertEqual(h.nextPlaybackAttack().frames,64)
        h.advancePlaybackAttack(); XCTAssertEqual(h.sample(),d)
        h.setMuted(false); h.prepareBuffer()
        XCTAssertEqual(h.sample(),d,"Publishing a gain/mute update must not undo an early chord")
        for _ in 802..<1600 { _ = h.sample() }
        XCTAssertEqual(h.sample(),c)
        XCTAssertEqual(h.snapshot().events[1].time,0.108)
    }

}
