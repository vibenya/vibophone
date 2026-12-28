import XCTest
@testable import MusicCore

final class HarmonyMelodicIntegrationTests: XCTestCase {
    /// Rendered contact starts at frame 100. UI releases at frame 700 but the
    /// command arrives at 900, after a future note and a different patch.
    private func recordedTake() -> LoopSnapshot {
        let rate = 8000.0, controls = AudioControls()
        controls.setPlaying(true)
        var patch = SynthPatch(); patch.echo = 0; patch.attack = 0.01; patch.release = 0.3
        controls.setSynthPatch(patch)
        let synth = SynthRenderer(sampleRate:rate,controls:controls)
        let loop = LiveLooper(sampleRate:rate,maximumSeconds:2)
        loop.attachTailSource(synth); loop.attachMelodicSource(synth)
        loop.armCapture(track:0,atTime:0,afterContact:controls.contactRevision)
        for frame in 0..<1100 {
            if frame == 100 { controls.noteOn(60,newContact:true) }
            if frame == 300 { controls.noteOn(64) }
            if frame == 800 {
                controls.noteOn(88,newContact:true)
                patch.cutoff = 0.1; controls.setSynthPatch(patch)
            }
            if frame == 900 { loop.endCapture(track:0,commit:true,atTime:700/rate) }
            synth.prepareBuffer()
            loop.prepareBuffer(atTime:Double(frame)/rate,liveContactRevision:synth.liveContactRevision)
            let left = synth.sample(); _ = loop.process(left:left,right:synth.rightSample)
        }
        loop.suspend()
        XCTAssertEqual(loop.lengthFrames(track:0),600)
        return loop.snapshot()
    }
    func testDelayedReleaseTrimsFutureMelodyAndKeepsPCMAndTailAtNewRate() throws {
        let take = recordedTake()
        let melody = try XCTUnwrap(take.melodies[0])
        XCTAssertEqual(melody.events.map { $0.state.first & 127 },[60,64])
        XCTAssertEqual(melody.events[0].time,0)
        XCTAssertEqual(melody.events[1].time,0.025,accuracy:0.000001)
        XCTAssertEqual(melody.duration,0.075,accuracy:0.000001)
        XCTAssertGreaterThan(take.tails[0].count,0)
        XCTAssertEqual(take.layers[0].count,600*8)
        XCTAssertTrue(melody.events.allSatisfy { $0.state.patch.cutoff > 0.5 })
        let decoded = try JSONDecoder().decode(LoopSnapshot.self,from:JSONEncoder().encode(take))
        let restored = LiveLooper(sampleRate:16000,maximumSeconds:2)
        XCTAssertTrue(restored.restore(decoded))
        XCTAssertFalse(restored.running)
        XCTAssertEqual(restored.lengthFrames(track:0),1200)
        let result = restored.snapshot()
        XCTAssertEqual(result.layers[0].count,take.layers[0].count*2)
        XCTAssertEqual(result.tails[0].count,take.tails[0].count*2)
        XCTAssertEqual(result.melodies[0]?.events.map { $0.state.first },melody.events.map { $0.state.first })
        XCTAssertEqual(result.melodies[0]?.events.map(\.time),melody.events.map(\.time))
    }
    func testHarmonyChangesEventPlaybackWithoutTouchingPCMAndLegacyStaysExact() throws {
        let take = recordedTake()
        func audio(_ saved:LoopSnapshot,_ harmony:HarmonyChord) -> [Float] {
            let loop = LiveLooper(sampleRate:8000,maximumSeconds:2)
            XCTAssertTrue(loop.restore(saved)); loop.playbackHarmony = harmony
            loop.start(); loop.prepareBuffer()
            var values = [Float]()
            for _ in 0..<1600 { values.append(loop.process(left:0,right:0).0) }
            loop.suspend()
            XCTAssertEqual(loop.snapshot().layers,saved.layers)
            return values
        }
        let c = HarmonyChord(root:60,minor:false), d = HarmonyChord(root:62,minor:false)
        let first = audio(take,c), second = audio(take,d)
        XCTAssertGreaterThan(zip(first,second).reduce(0.0) { $0+Double(abs($1.0-$1.1)) },0.1)
        var legacy = take; legacy.melodies = [nil,nil,nil,nil]; legacy.version = 4
        XCTAssertEqual(audio(legacy,c),audio(legacy,d))
    }
    func testDownsampledLastFrameEventCannotMakeNextSnapshotUnrestorable() {
        var first = MelodicFrame(); first.first = 128 | 60 | (80 << 8) | (1 << 16)
        var last = first; last.first = 128 | 67 | (80 << 8) | (2 << 16)
        let melody = MelodicLoopSnapshot(duration:3601.0/48000,
            events:[.init(time:0,state:first),.init(time:3600.0/48000,state:last)])
        let saved = LoopSnapshot(sampleRate:48000,muted:0,
            layers:[Data(repeating:0,count:3601*8),Data(),Data(),Data()],positions:[0,0,0,0],
            melodies:[melody,nil,nil,nil])
        let loop = LiveLooper(sampleRate:8000,maximumSeconds:2)
        XCTAssertTrue(loop.restore(saved))
        let roundTrip = loop.snapshot()
        XCTAssertEqual(loop.lengthFrames(track:0),600)
        XCTAssertTrue(MelodicLoopBank.valid(roundTrip.melodies))
        XCTAssertTrue(LiveLooper(sampleRate:8000,maximumSeconds:2).restore(roundTrip))
        XCTAssertEqual(roundTrip.melodies[0]?.events.count,1)
    }
    func testUntriggeredAndCancelledMelodicReplacementPreservesBothBanks() {
        let saved = recordedTake(), controls = AudioControls()
        controls.setPlaying(true)
        let synth = SynthRenderer(sampleRate:8000,controls:controls)
        let loop = LiveLooper(sampleRate:8000,maximumSeconds:2)
        loop.attachTailSource(synth); loop.attachMelodicSource(synth)
        XCTAssertTrue(loop.restore(saved))
        loop.armCapture(track:0,afterContact:controls.contactRevision)
        synth.prepareBuffer(); loop.prepareBuffer(liveContactRevision:synth.liveContactRevision)
        loop.endCapture(track:0,commit:true); loop.prepareBuffer()
        loop.armCapture(track:0,afterContact:controls.contactRevision)
        controls.noteOn(77,newContact:true); synth.prepareBuffer()
        loop.prepareBuffer(liveContactRevision:synth.liveContactRevision)
        for _ in 0..<300 { let l = synth.sample(); _ = loop.process(left:l,right:synth.rightSample) }
        loop.endCapture(track:0,commit:false); loop.prepareBuffer(); loop.suspend()
        let result = loop.snapshot()
        XCTAssertEqual(result.layers,saved.layers)
        XCTAssertEqual(result.melodies[0]?.events.map { $0.state.first },saved.melodies[0]?.events.map { $0.state.first })
        XCTAssertEqual(result.melodies[0]?.duration,saved.melodies[0]?.duration)
    }
    func testHarmonyCancelledReplacementAndDoubleTapClearCannotCommitPartialEvents() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:.init(root:60,minor:false))
        loop.arm(atTime:0); loop.select(.init(root:60,minor:false),atTime:1)
        loop.select(.init(root:67,minor:false),atTime:1.1); loop.release(atTime:1.3)
        let saved = loop.snapshot()
        loop.arm(atTime:2); loop.select(.init(root:62,minor:true),atTime:2.1)
        XCTAssertEqual(loop.snapshot().events,saved.events)
        loop.release(atTime:2.2,commit:false)
        XCTAssertEqual(loop.snapshot().events,saved.events)
        XCTAssertEqual(loop.duration,saved.duration)
        loop.arm(atTime:3); loop.select(.init(root:65,minor:false),atTime:3.1)
        loop.clear() // model's double tap action during capture
        loop.release(atTime:3.3)
        XCTAssertFalse(loop.occupied); XCTAssertFalse(loop.recording); XCTAssertFalse(loop.armed)
        XCTAssertTrue(loop.snapshot().events.isEmpty)
        XCTAssertEqual(loop.duration,0)
    }
}
