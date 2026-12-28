import XCTest
@testable import MusicCore

final class IntentTailLoopTests: XCTestCase {
    func testArmWaitsForNewContactNotHeldSoundAndEmptyReleasePreservesMute() {
        let controls = AudioControls(); controls.setPlaying(true)
        let synth = SynthRenderer(sampleRate:8000,controls:controls)
        let loop = LiveLooper(sampleRate:8000,maximumSeconds:2)
        controls.noteOn(57,newContact:true)
        func frame(_ index:Int) {
            synth.prepareBuffer(); loop.prepareBuffer(atTime:Double(index)/8000,liveContactRevision:synth.liveContactRevision)
            let left = synth.sample(); _ = loop.process(left:left,right:synth.rightSample)
        }
        frame(0)
        loop.armCapture(track:0,afterContact:controls.contactRevision)
        for i in 1..<900 { frame(i) }
        XCTAssertEqual(loop.armedTrack,0); XCTAssertEqual(loop.recordingTrack,-1)
        controls.noteOn(64,voice:1,newContact:true)
        for i in 900..<1900 { frame(i) }
        loop.endCapture(track:0,commit:true); frame(1900)
        XCTAssertEqual(loop.lengthFrames(track:0),1000)
        loop.setMuted(track:0,muted:true); frame(1901)
        loop.armCapture(track:0,afterContact:controls.contactRevision)
        for i in 1902..<22000 { frame(i) }
        XCTAssertEqual(loop.armedTrack,0); XCTAssertFalse(loop.captureLimitReached)
        loop.endCapture(track:0,commit:true); frame(22000)
        XCTAssertEqual(loop.lengthFrames(track:0),1000); XCTAssertEqual(loop.mutedMask,1)
    }
    func testContactCancelledBeforeItsFirstAudioBufferCannotTriggerCapture() {
        let controls = AudioControls(); controls.setPlaying(true)
        let synth = SynthRenderer(sampleRate:8000,controls:controls)
        let loop = LiveLooper(sampleRate:8000)
        loop.armCapture(track:0,afterContact:controls.contactRevision)
        controls.noteOn(57,newContact:true); controls.noteOff()
        synth.prepareBuffer(); loop.prepareBuffer(liveContactRevision:synth.liveContactRevision)
        XCTAssertEqual(synth.liveContactRevision,0)
        XCTAssertEqual(loop.armedTrack,0); XCTAssertEqual(loop.recordingTrack,-1)
    }
    func testRetunesPreserveContactIntentUntilRendererReadsIt() {
        let c = AudioControls(); c.setPlaying(true); let synth = SynthRenderer(sampleRate:8000,controls:c)
        c.noteOn(57,newContact:true)
        let intent = c.contactRevision
        c.noteOn(64); c.noteOn(76)
        synth.prepareBuffer()
        XCTAssertEqual(synth.liveContactRevision,intent)
        c.noteOn(55); synth.prepareBuffer()
        XCTAssertEqual(synth.liveContactRevision,intent)
    }
    func testTrueDSPReleaseTailSurvivesWithoutExtendingRepeatPeriodOrFollowingFutureNotes() {
        let rate = 8000.0
        let c = AudioControls(), referenceControls = AudioControls()
        var patch = SynthPatch(); patch.release = 0.45; patch.echo = 0.6; patch.detune = 0
        for controls in [c,referenceControls] {
            controls.setPlaying(true); controls.setSynthPatch(patch)
        }
        let synth = SynthRenderer(sampleRate:rate,controls:c)
        let reference = SynthRenderer(sampleRate:rate,controls:referenceControls)
        let loop = LiveLooper(sampleRate:rate,maximumSeconds:2)
        loop.attachTailSource(synth)
        loop.armCapture(track:0,afterContact:c.contactRevision)
        var expected = [Float]()
        for i in 0..<11000 {
            if i == 400 { c.noteOn(57,newContact:true); referenceControls.noteOn(57) }
            if i == 1400 { referenceControls.noteOff() }
            // A different future live note arrives before delayed UI release.
            if i == 1500 { c.noteOn(88,newContact:true) }
            if i == 1600 { loop.endCapture(track:0,commit:true,atTime:1400/rate) }
            synth.prepareBuffer(); reference.prepareBuffer()
            loop.prepareBuffer(atTime:Double(i)/rate,liveContactRevision:synth.liveContactRevision)
            let live = synth.sample(); _ = loop.process(left:live,right:synth.rightSample)
            let ref = reference.sample()
            if i >= 1400 && i < 2400 { expected.append(ref); expected.append(reference.rightSample) }
        }
        loop.suspend()
        let saved = loop.snapshot()
        XCTAssertEqual(saved.layers[0].count/8,1000)
        XCTAssertEqual(saved.version,7)
        XCTAssertGreaterThan(saved.tails[0].count,8000)
        let actual = saved.tails[0].withUnsafeBytes { raw in (0..<expected.count).map { raw.loadUnaligned(fromByteOffset:$0*4,as:Float.self) } }
        XCTAssertGreaterThan(actual.map(abs).max() ?? 0,0.01)
        for (a,b) in zip(actual,expected) { XCTAssertEqual(a,b,accuracy:0.0001) }
        let restored = LiveLooper(sampleRate:16000,maximumSeconds:2)
        XCTAssertTrue(restored.restore(saved))
        XCTAssertEqual(restored.lengthFrames(track:0),2000)
        XCTAssertEqual(restored.snapshot().tails[0].count,saved.tails[0].count*2)
    }
    func testSameBufferFutureNoteAndPatchCannotEnterReleaseTail() {
        let rate = 8000.0, c = AudioControls(), referenceControls = AudioControls()
        for controls in [c,referenceControls] { controls.setPlaying(true) }
        let synth = SynthRenderer(sampleRate:rate,controls:c), ref = SynthRenderer(sampleRate:rate,controls:referenceControls)
        let loop = LiveLooper(sampleRate:rate,maximumSeconds:2); loop.attachTailSource(synth)
        loop.armCapture(track:0,afterContact:c.contactRevision)
        var expected = [Float]()
        for i in 0..<2000 {
            if i == 100 { c.noteOn(57,newContact:true); referenceControls.noteOn(57) }
            if i == 1100 {
                loop.endCapture(track:0,commit:true,atTime:Double(i)/rate)
                c.noteOn(88,newContact:true)
                var future = SynthPatch(); future.waveform = 1; future.cutoff = 0.1; c.setSynthPatch(future)
                referenceControls.noteOff()
            }
            synth.prepareBuffer(); ref.prepareBuffer()
            loop.prepareBuffer(atTime:Double(i)/rate,liveContactRevision:synth.liveContactRevision)
            let live = synth.sample(); _ = loop.process(left:live,right:synth.rightSample)
            let actual = ref.sample()
            if i >= 1100 { expected.append(actual); expected.append(ref.rightSample) }
        }
        loop.suspend()
        let tail = loop.snapshot().tails[0]
        XCTAssertEqual(loop.lengthFrames(track:0),1000)
        tail.withUnsafeBytes { raw in
            for i in expected.indices { XCTAssertEqual(raw.loadUnaligned(fromByteOffset:i*4,as:Float.self),expected[i],accuracy:0.0001) }
        }
    }
    func testTailOverlapsRepeatedPeriodAndSnapshotWaitsForStableTailBank() {
        let rate = 8000.0, c = AudioControls(); c.setPlaying(true)
        let synth = SynthRenderer(sampleRate:rate,controls:c), loop = LiveLooper(sampleRate:rate,maximumSeconds:2)
        loop.attachTailSource(synth); loop.armCapture(track:0,afterContact:c.contactRevision)
        var playback = [Float](), liveAudio = [Float]()
        for i in 0..<10000 {
            if i == 100 { c.noteOn(57,newContact:true) }
            if i == 1100 { loop.endCapture(track:0,commit:true); loop.requestSnapshot() }
            synth.prepareBuffer(); loop.prepareBuffer(atTime:Double(i)/rate,liveContactRevision:synth.liveContactRevision)
            if i == 1200 { XCTAssertFalse(loop.snapshotAvailable) }
            let live = synth.sample(); let output = loop.process(left:live,right:synth.rightSample)
            if i >= 100 && i < 1100 { liveAudio.append(live) }
            if i >= 1100 { playback.append(output.0-live) }
        }
        XCTAssertTrue(loop.snapshotAvailable)
        let saved = loop.snapshot()
        XCTAssertEqual(saved.layers[0].count/8,1000); XCTAssertGreaterThan(saved.tails[0].count/8,1000)
        let tail = saved.tails[0].withUnsafeBytes { raw in (0..<saved.tails[0].count/8).map { raw.loadUnaligned(fromByteOffset:$0*8,as:Float.self) } }
        for frame in [20,900,1020,2200,5020,8010] {
            let p = frame%1000
            var expected = liveAudio[p], offset = p
            while offset < tail.count && offset <= frame { expected += tail[offset]; offset += 1000 }
            XCTAssertEqual(playback[frame],expected,accuracy:0.00001)
        }
        let frozenAge = saved.tailAges[0], frozenPosition = saved.positions[0]
        // Mutable phases keep moving, but the snapshot's phase and overlap age stay coherent.
        for _ in 0..<100 { let live = synth.sample(); _ = loop.process(left:live,right:synth.rightSample) }
        XCTAssertEqual(loop.snapshot().tailAges[0],frozenAge)
        XCTAssertEqual(loop.snapshot().positions[0],frozenPosition)
        loop.finishSnapshot(); loop.prepareBuffer()
    }

    func testMaximumReleaseRemainsNaturalBeyondOneSecond() {
        let rate = 8000.0, c = AudioControls(); c.setPlaying(true)
        var patch = SynthPatch(); patch.release = 1; patch.echo = 1
        c.setSynthPatch(patch)
        let synth = SynthRenderer(sampleRate:rate,controls:c), loop = LiveLooper(sampleRate:rate,maximumSeconds:2)
        loop.attachTailSource(synth); loop.armCapture(track:0,afterContact:c.contactRevision)
        for i in 0..<2000 {
            if i == 100 { c.noteOn(57,newContact:true) }
            if i == 1100 { loop.endCapture(track:0,commit:true) }
            synth.prepareBuffer(); loop.prepareBuffer(atTime:Double(i)/rate,liveContactRevision:synth.liveContactRevision)
            let sample = synth.sample(); _ = loop.process(left:sample,right:synth.rightSample)
        }
        loop.suspend()
        let tail = loop.snapshot().tails[0]
        XCTAssertGreaterThan(tail.count/8,32000); XCTAssertLessThanOrEqual(tail.count/8,40000)
        let laterEnergy = tail.withUnsafeBytes { raw in
            (8000..<16000).reduce(0.0) { sum,frame in let v = raw.loadUnaligned(fromByteOffset:frame*8,as:Float.self); return sum+Double(v*v) }
        }
        XCTAssertGreaterThan(laterEnergy,0.01)
        XCTAssertEqual(loop.lengthFrames(track:0),1000)
    }

    func testFirstRecordedSampleIsActualAttackBufferNotEarlierUITime() {
        let c = AudioControls(); c.setPlaying(true)
        let synth = SynthRenderer(sampleRate:8000,controls:c), loop = LiveLooper(sampleRate:8000)
        loop.armCapture(track:0,atTime:0,afterContact:c.contactRevision)
        var performed = [Float]()
        for frame in 0...400 {
            if frame == 37 { c.noteOn(57,newContact:true); c.noteOn(64) }
            if frame == 400 { loop.endCapture(track:0,commit:true,atTime:0.05) }
            if frame%128 == 0 {
                synth.prepareBuffer(); loop.prepareBuffer(atTime:Double(frame)/8000,liveContactRevision:synth.liveContactRevision)
            }
            let value = synth.sample(); _ = loop.process(left:value,right:synth.rightSample)
            if frame >= 128 && frame < 400 { performed.append(value); performed.append(synth.rightSample) }
        }
        loop.suspend()
        let bytes = loop.snapshot().layers[0]
        XCTAssertEqual(bytes.count/8,272)
        bytes.withUnsafeBytes { raw in
            for i in performed.indices { XCTAssertEqual(raw.loadUnaligned(fromByteOffset:i*4,as:Float.self),performed[i]) }
        }
    }
    func testTooLateHistoricalReleaseCancelsWithoutReplacingOrUnmuting() {
        let rate = 8000.0, c = AudioControls(); c.setPlaying(true)
        let synth = SynthRenderer(sampleRate:rate,controls:c), loop = LiveLooper(sampleRate:rate,maximumSeconds:2)
        let oldPCM = [Float](repeating:0.25,count:2000)
        let data = oldPCM.withUnsafeBytes { Data($0) }
        XCTAssertTrue(loop.restore(LoopSnapshot(sampleRate:rate,muted:1,layers:[data,Data(),Data(),Data()],positions:[0,0,0,0])))
        loop.attachTailSource(synth); loop.armCapture(track:0,afterContact:c.contactRevision)
        for frame in 0...7000 {
            if frame == 100 { c.noteOn(57,newContact:true) }
            if frame == 7000 { loop.endCapture(track:0,commit:true,atTime:0.2) }
            synth.prepareBuffer(); loop.prepareBuffer(atTime:Double(frame)/rate,liveContactRevision:synth.liveContactRevision)
            let value = synth.sample(); _ = loop.process(left:value,right:synth.rightSample)
        }
        loop.suspend()
        XCTAssertEqual(loop.snapshot().layers[0],data); XCTAssertEqual(loop.mutedMask,1)
        XCTAssertGreaterThan(loop.failureRevision,0)
    }

}
