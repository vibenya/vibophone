import XCTest
@testable import MusicCore

final class HarmonyArpeggioAlignmentTests: XCTestCase {
    private let rate = 8_000.0
    private let duration = 1.280
    private let chords = [60, 65, 67, 62].map { HarmonyChord(root: $0, minor: false) }

    private func playback(delay: Double, speed: Double = 1, dense: Bool = false,
                          align: Bool = true) -> (notes: [Int], followingNotes: [Int], events: [Double], period: Double) {
        let harmony = HarmonyLoop(sampleRate: rate, initialChord: chords[0])
        let pad = HarmonySynth(sampleRate: rate)
        var motion = HarmonyMotion()
        motion.rate = 1
        pad.setMotion(motion)
        let times = [0, 0.32, 0.64 + delay, dense ? 0.65 : 0.96]
        XCTAssertTrue(harmony.restore(.init(duration: duration,
                                           events: zip(times, chords).map { .init(time: $0, chord: $1) },
                                           muted: false, chord: chords[0])))
        harmony.setPlaying(true)
        let cycle = Int(duration * rate / speed)
        let attack = Int(0.64 * rate / speed)
        var notes: [Int] = [], followingNotes: [Int] = []
        for frame in 0..<(cycle * 2) {
            if frame % 256 == 0 {
                harmony.prepareBuffer(atTime: Double(frame) / rate, playbackRate: speed)
                pad.prepareBuffer(atTime: Double(frame) / rate, playbackRate: speed)
            }
            let chord = harmony.sample()
            pad.setChord(chord, audible: true, style: .arpeggio)
            let stepBefore = pad.triggeredSteps
            if align && pad.arpeggioAttackDue {
                _ = pad.sample(arpeggioChord: harmony.upcomingArpeggioChord())
            } else {
                _ = pad.sample()
            }
            if frame % cycle == attack {
                XCTAssertEqual(pad.triggeredSteps, stepBefore + 1)
                if delay > 0 { XCTAssertEqual(chord, chords[1]) }
                notes.append(pad.lastArpeggioNote)
            } else if frame % cycle == attack + Int(0.08 * rate / speed) {
                XCTAssertEqual(pad.triggeredSteps, stepBefore + 1)
                followingNotes.append(pad.lastArpeggioNote)
            }
        }
        let snapshot = harmony.snapshot()
        return (notes, followingNotes, snapshot.events.map(\.time), snapshot.duration)
    }

    func testFiveMillisecondsLateUsesUpcomingChordOnBothRepeats() {
        let baseline = playback(delay: 0.005, align: false)
        XCTAssertEqual(baseline.notes, [65, 65])
        let exact = playback(delay: 0)
        XCTAssertEqual(exact.notes, [67, 67])
        let corrected = playback(delay: 0.005)
        XCTAssertEqual(corrected.notes, exact.notes)
        XCTAssertEqual(corrected.followingNotes, [71, 71])
        XCTAssertEqual(corrected.followingNotes, baseline.followingNotes)
        XCTAssertEqual(corrected.events, baseline.events)
        XCTAssertEqual(corrected.events, [0, 0.32, 0.645, 0.96])
        XCTAssertEqual(corrected.period, baseline.period)
    }

    func testWindowUsesPhysicalMillisecondsAtCurrentSpeed() {
        XCTAssertEqual(playback(delay: 0.018).notes, [65, 65])
        XCTAssertEqual(playback(delay: 0.018, speed: 2).notes, [67, 67])
        XCTAssertEqual(playback(delay: 0.025, speed: 2).notes, [65, 65])
    }

    func testDenseRecordedChangesAreLeftAsPerformed() {
        XCTAssertEqual(playback(delay: 0.005, dense: true).notes, [65, 65])
    }

    func testManualSelectionAndNonArpeggioHaveNoLookahead() {
        let harmony = HarmonyLoop(sampleRate: rate, initialChord: chords[0])
        harmony.select(chords[1], atTime: 0)
        harmony.prepareBuffer()
        let chord = harmony.sample()
        XCTAssertEqual(chord, chords[1])
        XCTAssertNil(harmony.upcomingArpeggioChord())

        let pad = HarmonySynth(sampleRate: rate)
        pad.setChord(chord, audible: true, style: .pad)
        XCTAssertFalse(pad.arpeggioAttackDue)
        _ = pad.sample(arpeggioChord: chords[2])
        XCTAssertEqual(pad.triggeredSteps, 0)
    }

    func testLookaheadDoesNotCrossLoopSeam() {
        let harmony = HarmonyLoop(sampleRate: rate, initialChord: chords[0])
        XCTAssertTrue(harmony.restore(.init(duration: 0.2, events: [.init(time: 0, chord: chords[0]),
                                                                   .init(time: 0.1, chord: chords[1])],
                                           muted: false, chord: chords[0])))
        harmony.setPlaying(true)
        harmony.prepareBuffer()
        for _ in 0..<1_592 { _ = harmony.sample() }
        XCTAssertEqual(harmony.currentChord, chords[1])
        XCTAssertNil(harmony.upcomingArpeggioChord())
        for _ in 0..<8 { _ = harmony.sample() }
        XCTAssertEqual(harmony.sample(), chords[0])
    }
}
