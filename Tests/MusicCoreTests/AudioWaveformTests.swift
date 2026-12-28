import XCTest
@testable import MusicCore

final class AudioWaveformTests: XCTestCase {
    func testGrowingCapturePreservesEarlyTransientSilenceAndStereoPeak() {
        let waveform = AudioWaveform(capacity: 4, initialFramesPerBin: 1)
        waveform.append(left: 0.8, right: 0)
        for _ in 0..<7 { waveform.append(left: 0, right: 0) }
        waveform.append(left: 0, right: -0.6)
        waveform.publish()
        let summary = try! XCTUnwrap(waveform.snapshot())
        XCTAssertEqual(summary.recordedFrames, 9)
        XCTAssertEqual(summary.framesPerBin, 4)
        XCTAssertEqual(summary.peaks, [0.8, 0, 0.6])
        XCTAssertEqual(summary.normalizedRange(forBin: 2), 8.0 / 9.0 ... 1)
    }

    func testPartialFinalBinHasItsActualDuration() {
        let waveform = AudioWaveform(capacity: 4, initialFramesPerBin: 4)
        for _ in 0..<5 { waveform.append(left: 0.3, right: -0.2) }
        waveform.publish()
        let summary = try! XCTUnwrap(waveform.snapshot())
        XCTAssertEqual(summary.peaks, [0.3, 0.3])
        XCTAssertEqual(summary.normalizedRange(forBin: 0), 0 ... 0.8)
        XCTAssertEqual(summary.normalizedRange(forBin: 1), 0.8 ... 1)
    }

    func testResetPublishesEmptyAndDoesNotRetainPreviousRecording() {
        let waveform = AudioWaveform(capacity: 4, initialFramesPerBin: 1)
        for _ in 0..<100 { waveform.append(left: 1, right: 0) }
        waveform.publish()
        waveform.reset()
        waveform.publish()
        let empty = try! XCTUnwrap(waveform.snapshot())
        XCTAssertEqual(empty.recordedFrames, 0)
        XCTAssertEqual(empty.framesPerBin, 1)
        XCTAssertTrue(empty.peaks.isEmpty)
        waveform.append(left: 0, right: 0.25)
        waveform.publish()
        XCTAssertEqual(waveform.snapshot()?.peaks, [0.25])
    }

    func testNonfiniteSamplesDoNotPoisonRealAudioPeaks() {
        let waveform = AudioWaveform(capacity: 4, initialFramesPerBin: 1)
        waveform.append(left: .nan, right: -.infinity)
        waveform.append(left: .infinity, right: -0.7)
        waveform.append(left: -1.3, right: .nan)
        waveform.publish()
        XCTAssertEqual(waveform.snapshot()?.peaks, [0, 0.7, 1.3])
    }

    func testLongCaptureRemainsBoundedAndKeepsChronologicalEvents() {
        let waveform = AudioWaveform(capacity: 128, initialFramesPerBin: 1)
        for frame in 0..<100_001 {
            waveform.append(left: frame == 0 ? 0.2 : (frame == 100_000 ? 0.9 : 0), right: 0)
        }
        waveform.publish()
        let summary = try! XCTUnwrap(waveform.snapshot())
        XCTAssertEqual(summary.recordedFrames, 100_001)
        XCTAssertLessThanOrEqual(summary.peaks.count, 128)
        XCTAssertEqual(summary.peaks.first, 0.2)
        XCTAssertEqual(summary.peaks.last, 0.9)
        XCTAssertTrue(summary.peaks.dropFirst().dropLast().allSatisfy { $0 == 0 })
        XCTAssertEqual(summary.peaks.count, (summary.recordedFrames + summary.framesPerBin - 1) / summary.framesPerBin)
    }

    func testCommittedSummarySurvivesScratchCancellationAndReplacement() {
        let scratch = AudioWaveform(capacity: 4, initialFramesPerBin: 1)
        let slot = AudioWaveform(capacity: 4, initialFramesPerBin: 1)
        for _ in 0..<10 { scratch.append(left: 0.5, right: 0) }
        XCTAssertTrue(slot.copyCapture(from: scratch))
        slot.publish()
        let committed = slot.snapshot()
        scratch.reset()
        scratch.append(left: 1, right: 0)
        scratch.publish()
        XCTAssertEqual(slot.snapshot(), committed)
        XCTAssertTrue(slot.copyCapture(from: scratch))
        slot.publish()
        XCTAssertEqual(slot.snapshot()?.peaks, [1])
        XCTAssertEqual(slot.snapshot()?.recordedFrames, 1)
        XCTAssertFalse(slot.copyCapture(from: AudioWaveform(capacity: 8)))
        slot.publish()
        XCTAssertEqual(slot.snapshot()?.peaks, [1])
    }

    func testTrimmingPartialBinRemovesLateAttackButPreservesEarlierPeaks() {
        let waveform = AudioWaveform(capacity: 4, initialFramesPerBin: 2)
        for value: Float in [0.2, 0, 0, 0, 0.4, 1] { waveform.append(left: value, right: 0) }
        waveform.publish()
        XCTAssertEqual(waveform.snapshot()?.peaks, [0.2, 0, 1])
        XCTAssertEqual(waveform.currentFramesPerBin, 2)
        XCTAssertEqual(waveform.currentRecordedFrames, 6)
        XCTAssertTrue(waveform.truncate(toRecordedFrames: 5, lastBinPeak: 0.4))
        // Producer changes remain private until explicit publication.
        XCTAssertEqual(waveform.snapshot()?.recordedFrames, 6)
        waveform.publish()
        XCTAssertEqual(waveform.snapshot()?.peaks, [0.2, 0, 0.4])
        XCTAssertEqual(waveform.snapshot()?.normalizedRange(forBin: 2), 0.8 ... 1)
        XCTAssertEqual(waveform.currentRecordedFrames, 5)
    }

    func testTrimmingWholeBinsAfterCompactionClearsDiscardedFutureAudio() {
        let waveform = AudioWaveform(capacity: 4, initialFramesPerBin: 1)
        for frame in 0..<10 { waveform.append(left: frame < 4 ? 0.2 : 0.9, right: 0) }
        XCTAssertEqual(waveform.currentFramesPerBin, 4)
        XCTAssertTrue(waveform.truncate(toRecordedFrames: 4, lastBinPeak: 0.2))
        waveform.publish()
        XCTAssertEqual(waveform.snapshot()?.peaks, [0.2])
        XCTAssertEqual(waveform.snapshot()?.normalizedRange(forBin: 0), 0 ... 1)
        waveform.append(left: 0.1, right: 0)
        waveform.publish()
        XCTAssertEqual(waveform.snapshot()?.peaks, [0.2, 0.1])
        XCTAssertEqual(waveform.snapshot()?.recordedFrames, 5)
    }

    func testTrimmingRejectsEnlargementAndEmptyResetsCaptureWidth() {
        let waveform = AudioWaveform(capacity: 4, initialFramesPerBin: 1)
        for _ in 0..<10 { waveform.append(left: 0.5, right: 0) }
        waveform.publish()
        let original = waveform.snapshot()
        XCTAssertFalse(waveform.truncate(toRecordedFrames: 11, lastBinPeak: 1))
        XCTAssertFalse(waveform.truncate(toRecordedFrames: -1, lastBinPeak: 1))
        XCTAssertTrue(waveform.truncate(toRecordedFrames: 10, lastBinPeak: 0))
        waveform.publish()
        XCTAssertEqual(waveform.snapshot(), original)
        XCTAssertTrue(waveform.truncate(toRecordedFrames: 0, lastBinPeak: 1))
        waveform.publish()
        XCTAssertEqual(waveform.snapshot()?.peaks, [])
        XCTAssertEqual(waveform.currentRecordedFrames, 0)
        XCTAssertEqual(waveform.currentFramesPerBin, 1)
    }

    func testConcurrentPublicationReturnsCoherentRecordingOnly() {
        let waveform = AudioWaveform(capacity: 32, initialFramesPerBin: 1)
        let finished = expectation(description: "producer")
        DispatchQueue.global().async {
            for generation in 1...1_000 {
                waveform.reset()
                let value = Float(generation) / 1_000
                for _ in 0..<(generation % 128 + 1) { waveform.append(left: value, right: 0) }
                waveform.publish()
            }
            finished.fulfill()
        }
        for _ in 0..<3_000 {
            guard let summary = waveform.snapshot(), summary.recordedFrames > 0 else { continue }
            XCTAssertEqual(summary.peaks.count, (summary.recordedFrames + summary.framesPerBin - 1) / summary.framesPerBin)
            XCTAssertTrue(summary.peaks.allSatisfy { $0 == summary.peaks[0] }, "Mixed recording generations")
        }
        wait(for: [finished], timeout: 10)
    }
}
