import XCTest
@testable import MusicCore

final class HeldLoopTests: XCTestCase {
    func makeLoop() -> LiveLooper { LiveLooper(sampleRate: 100, maximumSeconds: 2) }
    func record(_ loop: LiveLooper, slot: Int, frames: Int, hit: Int) {
        loop.beginCapture(track: slot); loop.prepareBuffer()
        for i in 0..<frames { _ = loop.process(left: i == hit ? 0.5 : 0, right: 0) }
        loop.endCapture(track: slot, commit: true); loop.prepareBuffer()
    }
    func testHoldCapturesAttackBeforeThresholdAndReleaseStartsExactPerformedLength() {
        let loop = makeLoop()
        record(loop, slot: 0, frames: 73, hit: 3)
        XCTAssertEqual(loop.occupiedMask, 1)
        XCTAssertTrue(loop.running)
        XCTAssertEqual(loop.lengthFrames(track: 0), 73)
        for i in 0..<146 { XCTAssertEqual(loop.process(left: 0, right: 0).0, i % 73 == 3 ? 0.5 : 0, accuracy: 0.0001) }
    }
    func testValidReplacementBecomesAudibleEvenWhenOldSlotWasMutedAndTransportPaused() {
        let loop = makeLoop(); record(loop,slot:0,frames:73,hit:3)
        loop.setMuted(track:0,muted:true); loop.setMuted(track:1,muted:true); loop.stop(); loop.prepareBuffer()
        record(loop,slot:0,frames:49,hit:5)
        XCTAssertTrue(loop.running)
        XCTAssertEqual(loop.mutedMask,2,"Only the newly performed layer is enabled")
        for frame in 0..<49 { XCTAssertEqual(loop.process(left:0,right:0).0,frame == 5 ? 0.5 : 0,accuracy:0.0001) }
    }
    func testSnapshotPendingReplacementIsAudibleAndLaterExplicitMuteWins() {
        let loop = makeLoop(); record(loop,slot:0,frames:73,hit:3)
        loop.setMuted(track:0,muted:true); loop.prepareBuffer(); loop.requestSnapshot(); loop.prepareBuffer()
        record(loop,slot:0,frames:49,hit:5)
        for frame in 0..<6 { XCTAssertEqual(loop.process(left:0,right:0).0,frame == 5 ? 0.5 : 0,accuracy:0.0001) }
        loop.setMuted(track:0,muted:true); loop.prepareBuffer()
        loop.finishSnapshot(); loop.prepareBuffer()
        XCTAssertEqual(loop.mutedMask,1)
        for _ in 0..<49 { XCTAssertEqual(loop.process(left:0,right:0).0,0) }
    }
    func testCancelledReplacementKeepsMuteAndMuteChangesRequestAutosave() {
        let loop = makeLoop(); record(loop,slot:0,frames:73,hit:3)
        let revision = loop.revision
        loop.setMuted(track:0,muted:true); loop.prepareBuffer()
        XCTAssertGreaterThan(loop.revision,revision)
        loop.beginCapture(track:0); loop.prepareBuffer()
        for _ in 0..<49 { _ = loop.process(left:0.4,right:0) }
        loop.endCapture(track:0,commit:false); loop.prepareBuffer()
        XCTAssertEqual(loop.mutedMask,1); XCTAssertEqual(loop.lengthFrames(track:0),73)
    }
    func testRejectedHoldsAndSuspensionPreserveMutedOriginal() {
        for kind in 0..<3 {
            let loop = makeLoop(); record(loop,slot:0,frames:73,hit:3)
            loop.setMuted(track:0,muted:true); loop.stop(); loop.prepareBuffer()
            loop.beginCapture(track:0); loop.prepareBuffer()
            let frames = kind == 0 ? 12 : kind == 1 ? 201 : 49
            for _ in 0..<frames { _ = loop.process(left:0.8,right:0) }
            if kind == 2 { loop.suspend() }
            else { loop.endCapture(track:0,commit:true); loop.prepareBuffer() }
            XCTAssertEqual(loop.mutedMask,1); XCTAssertEqual(loop.lengthFrames(track:0),73)
            XCTAssertFalse(loop.running)
        }
    }
    func testIndependentLengthsKeepOtherSlotPhaseDuringReplacement() {
        let loop = makeLoop()
        record(loop, slot: 0, frames: 73, hit: 3)
        record(loop, slot: 1, frames: 101, hit: 40)
        XCTAssertEqual(loop.lengthFrames(track: 1), 101)
        XCTAssertEqual(loop.positionFrames(track: 0), 101 % 73)
        let before = loop.positionFrames(track: 1)
        record(loop, slot: 0, frames: 57, hit: 17)
        XCTAssertEqual(loop.lengthFrames(track: 0), 57)
        XCTAssertEqual(loop.positionFrames(track: 1), (before+57)%101)
        let otherPosition = loop.positionFrames(track: 1)
        for i in 0..<230 {
            let first: Float = i%57 == 17 ? 0.5 : 0
            let second: Float = (otherPosition+i)%101 == 40 ? 0.5 : 0
            XCTAssertEqual(loop.process(left:0,right:0).0, first+second, accuracy:0.0001)
        }
    }
    func testShortTapAndCancelledHoldKeepCompletedLayerAndPlayback() {
        let loop = makeLoop(); record(loop, slot: 0, frames: 73, hit: 3)
        loop.beginCapture(track:0); loop.prepareBuffer()
        for i in 0..<12 { XCTAssertEqual(loop.process(left:0,right:0).0,i == 3 ? 0.5 : 0,accuracy:0.0001) }
        loop.endCapture(track:0,commit:true); loop.prepareBuffer()
        XCTAssertEqual(loop.lengthFrames(track:0),73)
        loop.beginCapture(track:0); loop.prepareBuffer()
        for _ in 0..<50 { _ = loop.process(left:0.8,right:0) }
        loop.endCapture(track:0,commit:false); loop.prepareBuffer()
        XCTAssertEqual(loop.lengthFrames(track:0),73)
        XCTAssertEqual(loop.positionFrames(track:0),62)
    }
    func testEventTakeContinuesBeyondLegacyPCMCapacityAndReplacesOldLayer() {
        let controls = AudioControls()
        let synth = SynthRenderer(sampleRate: 8_000, controls: controls)
        let loop = LiveLooper(sampleRate: 8_000, maximumSeconds: 0.05)
        loop.attachMelodicSource(synth)
        controls.noteOn(60, velocity: 0.7, voice: 0)
        loop.armCapture(track:0,afterContact:0)
        loop.prepareBuffer(liveContactRevision:0)
        loop.prepareBuffer(liveContactRevision:1)
        for _ in 0..<3_201 { _ = loop.process(left:0.7,right:0) }
        XCTAssertFalse(loop.captureLimitReached)
        loop.endCapture(track:0,commit:true); loop.prepareBuffer()
        XCTAssertEqual(loop.lengthFrames(track:0),3_201)
        XCTAssertTrue(loop.running)
        loop.suspend()
        let saved = loop.snapshot()
        XCTAssertTrue(saved.layers[0].isEmpty, "Long event loops must not read beyond the bounded PCM buffer")
        XCTAssertNotNil(saved.melodies[0])
        let restored = LiveLooper(sampleRate:8_000,maximumSeconds:0.05)
        XCTAssertTrue(restored.restore(saved))
        XCTAssertEqual(restored.lengthFrames(track:0),3_201)
    }
    func testEndpointTimestampsRetainEarlyAttackAndTrimLateTail() {
        let loop = makeLoop()
        loop.prepareBuffer(atTime:0)
        for i in 0..<20 { _ = loop.process(left:i == 12 ? 0.7 : 0,right:0) }
        loop.beginCapture(track:0,atTime:0.1); loop.prepareBuffer(atTime:0.2)
        for i in 20..<83 { _ = loop.process(left:i == 80 ? 0.9 : 0,right:0) }
        loop.endCapture(track:0,commit:true,atTime:0.77); loop.prepareBuffer(atTime:0.83)
        XCTAssertEqual(loop.lengthFrames(track:0),67)
        for i in 0..<67 { XCTAssertEqual(loop.process(left:0,right:0).0,i == 2 ? 0.7 : 0,accuracy:0.0001) }
        let wave = loop.waveform(track:0)
        XCTAssertEqual(wave?.recordedFrames,67)
        XCTAssertLessThan(wave?.peaks.max() ?? 1,0.8,"Audio after finger release is absent from final waveform")
    }
    func testSnapshotHandoffCannotDelayTouchdownOrPlaybackOnRelease() {
        let loop = makeLoop(); record(loop,slot:0,frames:73,hit:3)
        loop.requestSnapshot(); loop.prepareBuffer()
        XCTAssertTrue(loop.snapshotAvailable)
        loop.beginCapture(track:1); loop.prepareBuffer()
        for i in 0..<49 { _ = loop.process(left:i == 5 ? 0.4 : 0,right:0) }
        loop.endCapture(track:1,commit:true); loop.prepareBuffer()
        // Save owns the old stable banks; the new take already plays from scratch.
        for _ in 0..<6 { _ = loop.process(left:0,right:0) }
        let saved = loop.snapshot()
        XCTAssertTrue(saved.layers[1].isEmpty)
        loop.finishSnapshot(); loop.prepareBuffer()
        XCTAssertEqual(loop.lengthFrames(track:1),49)
        XCTAssertEqual(loop.positionFrames(track:1),6)
        XCTAssertEqual(loop.waveform(track:1)?.peaks.max(),0.4)
    }
    func testPersistencePreservesDurationsPositionsMuteAndOldSessionCompatibility() throws {
        let loop = makeLoop(); record(loop,slot:0,frames:73,hit:3); record(loop,slot:1,frames:101,hit:40)
        loop.setMuted(track:1,muted:true); loop.prepareBuffer()
        loop.suspend()
        let snapshot = loop.snapshot()
        let restored = makeLoop(); XCTAssertTrue(restored.restore(snapshot))
        XCTAssertEqual(restored.lengthFrames(track:0),73); XCTAssertEqual(restored.lengthFrames(track:1),101)
        XCTAssertEqual(restored.positionFrames(track:0),28)
        XCTAssertEqual(restored.mutedMask,2); XCTAssertFalse(restored.running)
        XCTAssertEqual(restored.waveform(track:0)?.peaks.max(),0.5)
        let legacy = """
        {"version":2,"sampleRate":100,"bpm":120,"beats":3,"bars":1,"muted":0,"layers":["\(Data(repeating:0,count:1200).base64EncodedString())","","",""]}
        """
        XCTAssertTrue(restored.restore(try JSONDecoder().decode(LoopSnapshot.self,from:Data(legacy.utf8))))
        XCTAssertEqual(restored.lengthFrames(track:0),150)
    }
    func testFastDownUpInSameBufferNeverReplacesAnExistingLayer() {
        let loop = makeLoop(); record(loop,slot:0,frames:73,hit:3)
        loop.beginCapture(track:0); loop.endCapture(track:0,commit:true); loop.prepareBuffer()
        XCTAssertEqual(loop.lengthFrames(track:0),73)
        XCTAssertEqual(loop.recordingTrack,-1)
    }
    func testMuteDeleteAndSuspensionKeepOtherLayersAndReleaseCapture() {
        let loop = makeLoop(); record(loop,slot:0,frames:73,hit:3); record(loop,slot:1,frames:101,hit:40)
        loop.setMuted(track:0,muted:true); loop.delete(track:1); loop.prepareBuffer()
        for _ in 0..<150 { XCTAssertEqual(loop.process(left:0,right:0).0,0) }
        loop.beginCapture(track:0); loop.prepareBuffer()
        for _ in 0..<40 { _ = loop.process(left:0.8,right:0) }
        loop.suspend()
        XCTAssertEqual(loop.recordingTrack,-1); XCTAssertEqual(loop.lengthFrames(track:0),73)
        XCTAssertFalse(loop.running); XCTAssertEqual(loop.occupiedMask,1)
    }
    func testExactlyMinimumHoldCommitsAtIntegralSampleBoundary() {
        let loop = makeLoop()
        record(loop, slot: 0, frames: 28, hit: 4)
        XCTAssertEqual(loop.lengthFrames(track: 0), 28)
    }
    func testStopWhileSnapshotOwnsOldBankRetainsReleasedReplacement() {
        let loop = makeLoop(); record(loop, slot: 0, frames: 73, hit: 3)
        loop.requestSnapshot(); loop.prepareBuffer()
        record(loop, slot: 0, frames: 49, hit: 5)
        for _ in 0..<8 { _ = loop.process(left: 0, right: 0) }
        loop.stop(); loop.prepareBuffer()
        let old = loop.snapshot()
        XCTAssertEqual(old.layers[0].count, 73 * 8)
        loop.finishSnapshot(); loop.prepareBuffer()
        XCTAssertEqual(loop.lengthFrames(track: 0), 49)
        XCTAssertEqual(loop.positionFrames(track: 0), 8)
        XCTAssertEqual(loop.waveform(track: 0)?.peaks.max(), 0.5)
        XCTAssertFalse(loop.running)
    }
    func testCommandOverflowDuringSnapshotPreservesAlreadyReleasedTake() {
        let loop = makeLoop(); record(loop, slot: 0, frames: 73, hit: 3)
        loop.requestSnapshot(); loop.prepareBuffer()
        record(loop, slot: 1, frames: 49, hit: 5)
        for _ in 0..<65 { loop.start() }
        loop.prepareBuffer()
        XCTAssertGreaterThan(loop.failureRevision, 0)
        loop.finishSnapshot(); loop.prepareBuffer()
        XCTAssertEqual(loop.lengthFrames(track: 1), 49)
        XCTAssertEqual(loop.waveform(track: 1)?.peaks.max(), 0.5)
    }
    func testLateReleaseAtMaximumBoundaryKeepsValidPerformedTake() {
        let loop = makeLoop()
        loop.prepareBuffer(atTime: 0)
        loop.beginCapture(track: 0, atTime: 0); loop.prepareBuffer()
        for i in 0..<205 { _ = loop.process(left: i == 190 ? 0.4 : 0, right: 0) }
        loop.endCapture(track: 0, commit: true, atTime: 2)
        loop.prepareBuffer(atTime: 2.05)
        XCTAssertEqual(loop.lengthFrames(track: 0), 200)
        XCTAssertEqual(loop.waveform(track: 0)?.recordedFrames, 200)
    }
    func testQueuedCompletedReleaseSurvivesImmediateEngineSuspension() {
        let loop = makeLoop()
        loop.beginCapture(track: 0); loop.prepareBuffer()
        for i in 0..<49 { _ = loop.process(left: i == 5 ? 0.4 : 0, right: 0) }
        loop.endCapture(track: 0, commit: true)
        loop.suspend()
        XCTAssertEqual(loop.lengthFrames(track: 0), 49)
        XCTAssertFalse(loop.running)
    }
    func testRestoreResamplesEachLengthAndPhaseIndependently() {
        let loop = makeLoop(); record(loop, slot: 0, frames: 73, hit: 3)
        record(loop, slot: 1, frames: 101, hit: 40)
        loop.suspend()
        let restored = LiveLooper(sampleRate: 200, maximumSeconds: 2)
        XCTAssertTrue(restored.restore(loop.snapshot()))
        XCTAssertEqual(restored.lengthFrames(track: 0), 146)
        XCTAssertEqual(restored.lengthFrames(track: 1), 202)
        XCTAssertEqual(restored.positionFrames(track: 0), 56)
        XCTAssertEqual(restored.waveform(track: 0)?.recordedFrames, 146)
        restored.start(); restored.prepareBuffer()
        // Slot 1's recorded impulse has its time preserved after resampling.
        for frame in 0..<82 {
            let sample = restored.process(left: 0, right: 0).0
            if frame == 80 { XCTAssertEqual(sample, 0.5, accuracy: 0.0001) }
        }
    }
    func testMalformedRestoreLeavesExistingAudioAndPhaseIntact() {
        let loop = makeLoop(); record(loop, slot: 0, frames: 73, hit: 3)
        loop.suspend()
        let original = loop.snapshot()
        var invalid = [LoopSnapshot]()
        var candidate = original; candidate.version = 99; invalid.append(candidate)
        candidate = original; candidate.sampleRate = .nan; invalid.append(candidate)
        candidate = original; candidate.layers[3] = Data([1]); invalid.append(candidate)
        candidate = original; candidate.positions[0] = 73; invalid.append(candidate)
        candidate = original; candidate.positions[2] = 1; invalid.append(candidate)
        candidate = original; candidate.layers[1] = Data(repeating: 0, count: 201 * 8); invalid.append(candidate)
        candidate = original
        let notFinite: [Float] = [.nan, 0]
        candidate.layers[2] = notFinite.withUnsafeBytes { Data($0) }; invalid.append(candidate)
        for saved in invalid {
            XCTAssertFalse(loop.restore(saved))
            XCTAssertEqual(loop.snapshot().layers, original.layers)
            XCTAssertEqual(loop.snapshot().positions, original.positions)
        }
    }

    func testRecordingNeverRecapturesExistingLoopPlayback() {
        let loop = makeLoop(); record(loop, slot: 0, frames: 73, hit: 3)
        loop.beginCapture(track: 1); loop.prepareBuffer()
        for _ in 0..<101 { _ = loop.process(left: 0, right: 0) }
        loop.endCapture(track: 1, commit: true); loop.prepareBuffer()
        XCTAssertEqual(loop.lengthFrames(track: 1), 101)
        XCTAssertEqual(loop.waveform(track: 1)?.peaks.max(), 0)
        loop.setMuted(track: 0, muted: true); loop.prepareBuffer()
        for _ in 0..<101 { XCTAssertEqual(loop.process(left: 0, right: 0).0, 0) }
    }
    func testTouchdownOlderThanHistoryRejectsInsteadOfDroppingOnset() {
        let loop = makeLoop(); record(loop, slot: 0, frames: 73, hit: 3)
        loop.prepareBuffer(atTime: 10)
        loop.beginCapture(track: 0, atTime: 9); loop.prepareBuffer()
        for _ in 0..<49 { _ = loop.process(left: 0.8, right: 0) }
        loop.endCapture(track: 0, commit: true); loop.prepareBuffer()
        XCTAssertEqual(loop.lengthFrames(track: 0), 73)
        XCTAssertGreaterThan(loop.failureRevision, 0)
    }
    func testSnapshotFreezesPhaseMetadataAsPlaybackContinues() {
        let loop = makeLoop(); record(loop, slot: 0, frames: 73, hit: 3)
        loop.requestSnapshot(); loop.prepareBuffer()
        let frozen = loop.snapshot()
        for _ in 0..<51 { _ = loop.process(left: 0, right: 0) }
        XCTAssertEqual(loop.snapshot().positions, frozen.positions)
        XCTAssertEqual(loop.positionFrames(track: 0), 51)
        loop.finishSnapshot(); loop.prepareBuffer()
        loop.suspend()
        XCTAssertEqual(loop.snapshot().positions[0], 51)
    }

}
