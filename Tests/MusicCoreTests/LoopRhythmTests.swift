import XCTest
@testable import MusicCore

final class LoopRhythmTests: XCTestCase {
    let chord = HarmonyChord(root: 60, minor: false)

    private func melody(outlier: Double, overlap: Bool = false) -> MelodicLoopSnapshot {
        var events = [MelodicEvent(time: 0, state: MelodicFrame())]
        var revision = 0
        for cycle in 0..<3 {
            let start = Double(cycle) * 0.6 + 0.08
            for (index, (note, time)) in [(60, 0.0), (64, 0.17), (67, 0.415)].enumerated() {
                revision += 1
                var on = MelodicFrame()
                on.first = UInt64(note | 128 | (100 << 8) | (revision << 16))
                if overlap && cycle == 1 && index == 1 { on.second = on.first }
                let t = start + time + (cycle == 1 && index == 1 ? outlier : 0)
                events.append(.init(time: t, state: on))
                on.first &= ~128
                on.second &= ~128
                events.append(.init(time: t + 0.06, state: on))
            }
        }
        return .init(duration: 1.88, events: events)
    }

    func testRepairsLateAndEarlyAttacksWithTheirReleaseWithoutStraighteningSyncopation() throws {
        for offset in [0.018, -0.018] {
            let take = melody(outlier: offset)
            let repair = try XCTUnwrap(LoopRhythm.melody(take).first)
            XCTAssertEqual(LoopRhythm.melody(take).count, 1)
            XCTAssertEqual(repair.first, 9)
            XCTAssertEqual(repair.last, 10)
            XCTAssertEqual(repair.shift, -offset, accuracy: 0.000_001)
            XCTAssertEqual(take.events[5].time, 0.495, accuracy: 0.000_001)
        }
    }

    func testLeavesAmbiguousLargeVariationsAndOverlappingVoicesAsPerformed() {
        XCTAssertTrue(LoopRhythm.melody(melody(outlier: 0)).isEmpty)
        XCTAssertTrue(LoopRhythm.melody(melody(outlier: 0.05)).isEmpty)
        XCTAssertTrue(LoopRhythm.melody(melody(outlier: 0.018, overlap: true)).isEmpty)
        var twoOccurrences = melody(outlier: 0.018)
        twoOccurrences.events.removeLast(6)
        XCTAssertTrue(LoopRhythm.melody(twoOccurrences).isEmpty)
        var changedPatch = melody(outlier: 0.018)
        changedPatch.events[9].state.patch.release = 0.8
        XCTAssertTrue(LoopRhythm.melody(changedPatch).isEmpty)
    }

    func testMelodyPlaybackAdoptsRepairOnWrapAndRejectsAnOldTake() {
        let take = melody(outlier: -0.018)
        let bank = MelodicLoopBank(sampleRate: 8_000)
        let length = Int(take.duration * 8_000)
        XCTAssertTrue(bank.restore([take, nil, nil, nil]))
        let revision = bank.rhythmRevisions()[0]
        let raw = Int((0.832 * 8_000).rounded()), corrected = Int((0.85 * 8_000).rounded())
        for pos in 0..<length {
            if pos == 100 { bank.publishRhythm(LoopRhythm.melody(take).first, revision: revision, track: 0) }
            _ = bank.sample(track: 0, position: pos, length: length, harmony: nil)
            if pos == raw { XCTAssertTrue(bank.renderedGate(track: 0, voice: 0)) }
        }
        for pos in 0...corrected + 480 {
            if pos == raw {
                let next = bank.nextAttack(track: 0, position: pos, length: length)
                XCTAssertEqual(next.frames, corrected - raw)
                XCTAssertFalse(next.canAdvance)
                bank.advanceNextAttack(track: 0, position: pos, length: length)
            }
            _ = bank.sample(track: 0, position: pos, length: length, harmony: nil)
            if pos == raw || pos == corrected + 480 { XCTAssertFalse(bank.renderedGate(track: 0, voice: 0)) }
            if pos == corrected || pos == corrected + 479 { XCTAssertTrue(bank.renderedGate(track: 0, voice: 0)) }
        }
        XCTAssertEqual(bank.snapshot()[0]?.events.map(\.time), take.events.map(\.time))
        let replacement = melody(outlier: 0.015)
        XCTAssertTrue(bank.restore([replacement, nil, nil, nil]))
        bank.publishRhythm(LoopRhythm.melody(take).first, revision: revision, track: 0)
        for pos in 0...6_920 {
            _ = bank.sample(track: 0, position: pos, length: length, harmony: nil)
            if pos == corrected { XCTAssertFalse(bank.renderedGate(track: 0, voice: 0)) }
        }
        XCTAssertTrue(bank.renderedGate(track: 0, voice: 0))
    }

    func testLiveLooperRecordsTheCorrectedPlaybackFrameAndKeepsPCMOnlySamples() throws {
        let take = melody(outlier: 0.018)
        var eventTake = take
        for index in eventTake.events.indices {
            eventTake.events[index].state.touch0 = .init(0.5, 0.5)
        }
        let rate = 8_000.0
        let pcm = Array(repeating: Float(0.125), count: 800 * 2).withUnsafeBytes { Data($0) }
        let snapshot = LoopSnapshot(sampleRate: rate, muted: 0, layers: [Data(), pcm, Data(), Data()],
                                    positions: [0, 0, 0, 0], melodies: [eventTake, nil, nil, nil])
        let loop = LiveLooper(sampleRate: rate, maximumSeconds: 2)
        XCTAssertTrue(loop.restore(snapshot))
        let repair = try XCTUnwrap(LoopRhythm.melody(eventTake).first)
        loop.publishRhythm([repair, nil, nil, nil], revisions: loop.rhythmRevisions())
        let capture = PerformanceCapture(sampleRate: rate, duration: 2)
        loop.performanceCapture = capture
        loop.start()
        let count = 8_000
        for start in stride(from: 0, to: count, by: 80) {
            capture.beginBuffer(frameCount: 80, capturing: true)
            loop.prepareBuffer()
            for frame in start..<start + 80 {
                let mix = loop.process(left: 0.25, right: -0.25)
                if frame == 100 {
                    XCTAssertEqual(mix.0, 0.375)
                    XCTAssertEqual(mix.1, -0.125)
                }
                capture.recordSample(left: mix.0, right: mix.1)
            }
            capture.endBuffer()
        }
        let rendered = try XCTUnwrap(capture.snapshot())
        let attacks = rendered.touches.filter { $0.kind == .attack && $0.note == 64 }
        XCTAssertEqual(attacks.map(\.frame), [2_000, 6_800])
        XCTAssertEqual(loop.lengthFrames(track: 0), Int((take.duration * rate).rounded()))
        loop.suspend()
        let saved = loop.snapshot()
        XCTAssertEqual(saved.melodies[0]?.events.map(\.time), take.events.map(\.time))
        XCTAssertEqual(saved.layers[1], pcm)
    }

    func testProtectedAttackIsStillAnAnchorButCannotBePulled() {
        let due = PlaybackAttack(frames: 0, spacing: 800)
        let protected = PlaybackAttack(frames: 64, spacing: 800, canAdvance: false)
        XCTAssertEqual(PlaybackEventAlignment(sampleRate: 8_000).advanceMask(lead: due, harmony: protected), 0)
        let anchor = PlaybackAttack(frames: 0, spacing: 800, canAdvance: false)
        XCTAssertEqual(PlaybackEventAlignment(sampleRate: 8_000).advanceMask(
            lead: anchor, harmony: .init(frames: 64, spacing: 800)), 2)
    }

    func testHarmonyNeedsIndependentPerformedOccurrences() throws {
        let progression = [60, 65, 67]
        var events: [HarmonyEvent] = []
        for cycle in 0..<3 {
            for (index, note) in progression.enumerated() {
                let offset = cycle == 1 && index == 1 ? 0.015 : 0
                events.append(.init(time: Double(cycle) * 0.9 + [0, 0.22, 0.53][index] + offset,
                                    chord: .init(root: note, minor: false)))
            }
        }
        let snapshot = HarmonyLoopSnapshot(duration: 2.7, events: events, muted: false, chord: chord)
        let repair = try XCTUnwrap(LoopRhythm.harmony(snapshot).first)
        XCTAssertEqual(repair.first, 4)
        XCTAssertEqual(repair.last, 4)
        XCTAssertEqual(repair.shift, -0.015, accuracy: 0.000_001)
        let unique = HarmonyLoopSnapshot(duration: 0.9, events: Array(events.prefix(3)), muted: false, chord: chord)
        XCTAssertTrue(LoopRhythm.harmony(unique).isEmpty)

        let loop = HarmonyLoop(sampleRate: 8_000, initialChord: chord)
        XCTAssertTrue(loop.restore(snapshot))
        loop.setPlaying(true)
        loop.prepareBuffer()
        let corrected = 8_960, original = 9_080, length = 21_600
        for frame in 0...2 * length {
            let phase = frame % length
            if phase == corrected - 1 {
                XCTAssertEqual(loop.nextPlaybackAttack().frames, 1)
                XCTAssertFalse(loop.nextPlaybackAttack().canAdvance)
                loop.advancePlaybackAttack()
            }
            let played = loop.sample()
            if phase == corrected - 1 { XCTAssertEqual(played.root, 60) }
            if phase == corrected || phase == original { XCTAssertEqual(played.root, 65) }
            if phase == 0 { XCTAssertEqual(played.root, 60) }
        }
        XCTAssertEqual(loop.snapshot().events, snapshot.events)
        XCTAssertEqual(loop.snapshot().duration, snapshot.duration)
    }
}
