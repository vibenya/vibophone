import XCTest
@testable import MusicCore

final class PlaybackSpeedTests: XCTestCase {
    private func pcm(_ values:[Float]) -> Data { values.withUnsafeBytes { Data($0) } }
    func testPlaybackRateChangesAdvancePhaseWithoutResettingAndInterpolateLegacyPCM() {
        let values = (0..<1000).flatMap { i in [Float(i)/1000,Float(i)/1000] }
        let loop = LiveLooper(sampleRate:1000,maximumSeconds:2)
        XCTAssertTrue(loop.restore(.init(sampleRate:1000,muted:0,layers:[pcm(values),Data(),Data(),Data()],positions:[100,0,0,0])))
        loop.start(); loop.prepareBuffer(playbackRate:0.5)
        XCTAssertEqual(loop.process(left:0,right:0).0,0.1,accuracy:0.000001)
        XCTAssertEqual(loop.process(left:0,right:0).0,0.1005,accuracy:0.000001)
        XCTAssertEqual(loop.positionFrames(track:0),101)
        loop.prepareBuffer(playbackRate:2)
        for _ in 0..<100 { _ = loop.process(left:0,right:0) }
        XCTAssertEqual(loop.positionFrames(track:0),301)
        loop.prepareBuffer(playbackRate:1)
        XCTAssertEqual(loop.positionFrames(track:0),301,"Changing speed must not seek")
    }
    func testLateReleaseUsesActualRateHistoryAcrossChanges() {
        let loop = LiveLooper(sampleRate:1000,maximumSeconds:2)
        loop.beginCapture(track:0,atTime:0)
        loop.prepareBuffer(atTime:0,playbackRate:2)
        for _ in 0..<400 { _ = loop.process(left:0.1,right:0.1) }
        loop.prepareBuffer(atTime:0.4,playbackRate:0.5)
        for _ in 0..<400 { _ = loop.process(left:0.1,right:0.1) }
        loop.endCapture(track:0,commit:true,atTime:0.3)
        loop.prepareBuffer(atTime:0.8,playbackRate:0.5)
        XCTAssertEqual(loop.lengthFrames(track:0),600,"0.3s was performed at2x, before the later speed change")
        loop.suspend()
        XCTAssertEqual(loop.snapshot().layers[0].count/8,600)
    }
    func testRecordedEventsUseMusicalTimeAndReplayAtThePerformedSpeedWithoutPitchShift() {
        let controls = AudioControls(); controls.setPlaying(true)
        let synth = SynthRenderer(sampleRate:8000,controls:controls)
        let loop = LiveLooper(sampleRate:8000,maximumSeconds:2)
        loop.attachMelodicSource(synth)
        loop.armCapture(track:0,atTime:0,afterContact:0)
        controls.noteOn(57,newContact:true); synth.prepareBuffer(); synth.setHarmony(nil)
        loop.prepareBuffer(atTime:0,liveContactRevision:synth.liveContactRevision,playbackRate:2)
        for frame in 0..<400 {
            if frame == 200 { controls.noteOn(64,newContact:true); synth.prepareBuffer(); synth.setHarmony(nil) }
            _ = loop.process(left:synth.sample(),right:synth.rightSample)
        }
        loop.endCapture(track:0,commit:true,atTime:0.05); loop.prepareBuffer(atTime:0.05,playbackRate:2)
        loop.suspend()
        let saved = loop.snapshot(), tape = saved.melodies[0]!
        XCTAssertEqual(tape.duration,0.1,accuracy:0.000001)
        XCTAssertEqual(tape.events[1].time,0.05,accuracy:0.000001)
        XCTAssertEqual(Int(tape.events[0].state.first & 127),57)
        XCTAssertEqual(Int(tape.events[1].state.first & 127),64)
        XCTAssertTrue(MelodicLoopBank.valid(saved.melodies))
    }
    func testFractionalSpeedKeepsIndependentLoopsInPhaseAcrossHundredsOfWraps() {
        let loop = LiveLooper(sampleRate:1000,maximumSeconds:2)
        let a = [Float](repeating:0.1,count:734), b = [Float](repeating:0.1,count:1106)
        XCTAssertTrue(loop.restore(.init(sampleRate:1000,muted:0,layers:[pcm(a),pcm(b),Data(),Data()],positions:[0,0,0,0])))
        loop.start(); loop.prepareBuffer(playbackRate:1.3)
        for frame in 1...200000 {
            _ = loop.process(left:0,right:0)
            if frame%997 == 0 {
                let expected = Double(frame)*1.3
                for (slot,length) in [367,553].enumerated() {
                    let phase = expected.truncatingRemainder(dividingBy:Double(length))
                    let actual = loop.positionFrames(track:slot)
                    let circularError = min(abs(Double(actual)-phase),Double(length)-abs(Double(actual)-phase))
                    XCTAssertLessThanOrEqual(circularError,1.000001,"Fractional remainders must survive every wrap")
                }
            }
        }
    }
    func testEventVoicePitchAndEnvelopeDoNotChangeWithPlaybackRate() {
        var frame = MelodicFrame(); frame.first = UInt64(57 | 128 | (100 << 8) | (1 << 16))
        let tape = MelodicLoopSnapshot(duration:1,events:[.init(time:0,state:frame)])
        let saved = LoopSnapshot(sampleRate:8000,muted:0,layers:[Data(count:8000*8),Data(),Data(),Data()],positions:[0,0,0,0],melodies:[tape,nil,nil,nil])
        let slow = LiveLooper(sampleRate:8000,maximumSeconds:2), fast = LiveLooper(sampleRate:8000,maximumSeconds:2)
        XCTAssertTrue(slow.restore(saved)); XCTAssertTrue(fast.restore(saved))
        slow.start(); fast.start(); slow.prepareBuffer(playbackRate:0.5); fast.prepareBuffer(playbackRate:2)
        var energy:Float = 0
        for _ in 0..<3000 {
            let a = slow.process(left:0,right:0), b = fast.process(left:0,right:0)
            XCTAssertEqual(a.0,b.0,accuracy:0.000001)
            energy += a.0*a.0
        }
        XCTAssertGreaterThan(energy,0.01)
    }
    func testCompletedTakeRemainsVisibleWhileSnapshotOwnsItsDestination() {
        let loop = LiveLooper(sampleRate:1000,maximumSeconds:2)
        loop.requestSnapshot(); loop.prepareBuffer()
        XCTAssertTrue(loop.snapshotAvailable)
        loop.beginCapture(track:0); loop.prepareBuffer()
        for _ in 0..<400 { _ = loop.process(left:0.1,right:0.1) }
        loop.endCapture(track:0,commit:true); loop.prepareBuffer()
        XCTAssertEqual(loop.occupiedMask,0)
        XCTAssertEqual(loop.pendingPlaybackTrack,0)
        XCTAssertTrue(loop.running)
        loop.finishSnapshot(); loop.prepareBuffer()
        XCTAssertEqual(loop.pendingPlaybackTrack,-1)
        XCTAssertEqual(loop.occupiedMask,1)
    }

}
