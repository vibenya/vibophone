import Foundation
import Synchronization

/// A playback-only translation of one isolated note or chord change.
enum LoopRhythm {
    struct Repair: Equatable, Sendable {
        let first: Int
        let last: Int
        let microseconds: Int

        init(first: Int, last: Int, shift: Double) {
            self.first = first
            self.last = last
            microseconds = Int((shift * 1_000_000).rounded())
        }

        var shift: Double { Double(microseconds) / 1_000_000 }
    }

    private struct Gesture<Signature: Equatable> {
        let signature: Signature
        let first: Int
        let last: Int
        let time: Double
    }

    private static let maximumShift = 0.024
    private static let agreement = 0.004
    private static let clearance = 0.050

    static func melody(_ take: MelodicLoopSnapshot) -> [Repair] {
        // Only an isolated note can move with all of its states without
        // changing the timing or articulation of another voice.
        var gestures: [Gesture<Int>] = []
        var active: (first: Int, voice: Int, word: UInt64)?
        for (index, event) in take.events.enumerated() {
            let f = event.state
            if let note = active {
                guard (0..<3).allSatisfy({ $0 == note.voice || f.word($0) & 128 == 0 }) else { return [] }
                let word = f.word(note.voice)
                if word & 128 == 0 {
                    gestures.append(.init(signature: Int(note.word & 127), first: note.first, last: index,
                                          time: take.events[note.first].time))
                    guard gestures.count <= 384 else { return [] }
                    active = nil
                } else if word != note.word {
                    return [] // legato, retrigger or articulation changes
                }
            } else if let voice = (0..<3).first(where: { f.word($0) & 128 != 0 }) {
                guard (0..<3).allSatisfy({ $0 == voice || f.word($0) & 128 == 0 }) else { return [] }
                active = (index, voice, f.word(voice))
            }
        }
        guard active == nil,
              let repair = candidate(gestures, duration: take.duration) else { return [] }
        let first = take.events[repair.first].time
        let end = take.events[repair.last].time
        guard end - first >= clearance,
              repair.first > 0, repair.last + 1 < take.events.count,
              min(first, first + repair.shift) - take.events[repair.first - 1].time > clearance,
              take.events[repair.last + 1].time - max(end, end + repair.shift) > clearance else { return [] }
        let prior = take.events[repair.first - 1].state
        let attack = take.events[repair.first].state
        guard let voice = (0..<3).first(where: { attack.word($0) & 128 != 0 }),
              (repair.first...repair.last).allSatisfy({
            let state = take.events[$0].state
            return state.patch == prior.patch && state.bassPatch == prior.bassPatch
                && state.harmonyTonic == prior.harmonyTonic
                && (0..<3).allSatisfy { other in
                    other == voice || (state.word(other) == prior.word(other)
                        && state.bend(other) == prior.bend(other)
                        && state.expression(other) == prior.expression(other)
                        && state.touch(other) == prior.touch(other))
                }
        }) else { return [] }
        return [repair]
    }

    static func harmony(_ take: HarmonyLoopSnapshot) -> [Repair] {
        let gestures = take.events.enumerated().map {
            Gesture(signature: $0.element.chord, first: $0.offset, last: $0.offset, time: $0.element.time)
        }
        return candidate(gestures, duration: take.duration).map { [$0] } ?? []
    }

    /// Require one outlier in an otherwise consistently timed, uniquely
    /// identifiable motif. Compare matching roles, never a regular grid.
    private static func candidate<S>(_ gestures: [Gesture<S>], duration: Double) -> Repair? {
        guard gestures.count >= 9 else { return nil }
        guard let width = (3...min(32, gestures.count / 3)).first(where: { width in
            gestures.count.isMultiple(of: width)
                && (0..<gestures.count).allSatisfy { gestures[$0].signature == gestures[$0 % width].signature }
                && (1..<width).allSatisfy { gestures[$0].signature != gestures[0].signature }
        }) else { return nil }
        let passes = gestures.count / width
        let periods = (1..<passes).map { gestures[$0 * width].time - gestures[($0 - 1) * width].time }
        guard let shortest = periods.min(), let longest = periods.max(),
              shortest >= 0.3, longest - shortest <= agreement else { return nil }

        var result: Repair?
        for role in 1..<width {
            let offsets = (0..<passes).map { pass in
                (pass: pass, value: gestures[pass * width + role].time - gestures[pass * width].time)
            }.sorted { $0.value < $1.value }
            guard let low = offsets.first, let high = offsets.last else { return nil }
            if high.value - low.value <= agreement { continue }
            let middle = offsets[offsets.count / 2].value
            let early = middle - low.value > agreement
            let late = high.value - middle > agreement
            guard result == nil, early != late else { return nil }
            let consensus = early ? offsets.dropFirst() : offsets.dropLast()
            guard let first = consensus.first, let last = consensus.last,
                  last.value - first.value <= agreement else { return nil }
            let outlier = early ? low : high
            let shift = consensus[consensus.index(consensus.startIndex, offsetBy: (consensus.count - 1) / 2)].value - outlier.value
            guard (0.008...maximumShift).contains(abs(shift)) else { return nil }
            let index = outlier.pass * width + role
            let gesture = gestures[index]
            let target = gesture.time + shift
            let following = index + 1 < gestures.count ? gestures[index + 1].time : duration
            guard target > clearance, duration - target > clearance,
                  min(target, gesture.time) - gestures[index - 1].time > clearance,
                  following - max(target, gesture.time) > clearance else { return nil }
            result = Repair(first: gesture.first, last: gesture.last, shift: shift)
        }
        return result
    }
}

/// UI publishes a bounded repair after analyzing immutable snapshots. Audio
/// reads it only when entering a loop. Everything read concurrently is atomic.
final class LoopRhythmMailbox {
    private let sequence = Atomic<UInt64>(0)
    private let take = Atomic<UInt64>(0)
    private let word = Atomic<UInt64>(0)

    func publish(_ repair: LoopRhythm.Repair?, for revision: UInt64) {
        let old = sequence.load(ordering: .sequentiallyConsistent)
        sequence.store(old &+ 1, ordering: .sequentiallyConsistent)
        let encoded = repair.map {
            UInt64($0.first) << 32 | UInt64($0.last) << 16 | UInt64(UInt16(bitPattern: Int16($0.microseconds)))
        } ?? 0
        word.store(encoded, ordering: .sequentiallyConsistent)
        take.store(revision, ordering: .sequentiallyConsistent)
        sequence.store(old &+ 2, ordering: .sequentiallyConsistent)
    }

    func read(for revision: UInt64) -> LoopRhythm.Repair? {
        let before = sequence.load(ordering: .sequentiallyConsistent)
        guard before & 1 == 0, take.load(ordering: .sequentiallyConsistent) == revision else { return nil }
        let encoded = word.load(ordering: .sequentiallyConsistent)
        guard encoded != 0, before == sequence.load(ordering: .sequentiallyConsistent) else { return nil }
        return .init(first: Int(encoded >> 32), last: Int((encoded >> 16) & 65535),
                     shift: Double(Int16(bitPattern: UInt16(encoded & 65535))) / 1_000_000)
    }
}
