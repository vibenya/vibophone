import Foundation

/// A performed harmonic choice; no progression or timing is inferred.
public struct HarmonyChord: Codable, Equatable, Sendable, Hashable {
    public let root: Int
    public let minor: Bool
    public init(root: Int, minor: Bool) { self.root = min(84,max(24,root)); self.minor = minor }
    public var rootPitchClass: Int { (root % 12 + 12) % 12 }
    public var notes: [Int] { [note(at:0),note(at:1),note(at:2)] }
    public func note(at index: Int) -> Int {
        let step = (index % 3 + 3) % 3
        return root + (step == 0 ? 0 : step == 1 ? (minor ? 3 : 4) : 7) + (index / 3) * 12
    }
    public var label: String { ["C","C♯","D","E♭","E","F","F♯","G","A♭","A","B♭","B"][rootPitchClass] + (minor ? "m" : "") }
    /// Nearest triad tone for the chord demonstration, downward on ties.
    /// Melody following uses melodyShift instead, preserving intervals.
    public func map(midi: Int) -> Int {
        let bounded = min(100,max(24,midi))
        for distance in 0...6 {
            var direction = -1
            while direction <= 1 {
                defer { direction += 2 }
                let candidate = bounded + distance * direction
                guard (24...100).contains(candidate) else { continue }
                let relative = (candidate-rootPitchClass+120)%12
                if relative == 0 || relative == (minor ? 3 : 4) || relative == 7 { return candidate }
            }
        }
        return bounded
    }
    /// One offset for the whole melody; chord quality never erases its intervals.
    /// Choose the nearest register, downward at the tritone tie.
    public func melodyShift(from tonic: Int) -> Int {
        let delta = (rootPitchClass - (tonic % 12 + 12) % 12 + 12) % 12
        return delta >= 6 ? delta - 12 : delta
    }
    public func transposed(semitones: Int) -> HarmonyChord {
        var note = root + semitones % 12
        while note > 84 { note -= 12 }
        while note < 24 { note += 12 }
        return .init(root:note,minor:minor)
    }
    var word: UInt64 { UInt64(root) | (minor ? 128 : 0) }
    init(word: UInt64) { self.init(root:Int(word & 127),minor:word & 128 != 0) }
    var valid: Bool { (24...84).contains(root) }
}

/// Six familiar related major/minor triads, chosen explicitly by the player.
public struct HarmonyCircle: Sendable {
    public let chords: [HarmonyChord]
    /// Preserve a performed root when its major/minor quality changes with the
    /// mode. If that root is unavailable, use the nearest available root with
    /// stable circle order breaking ties; never invent an unavailable chord.
    public func reconciled(_ chord: HarmonyChord) -> HarmonyChord {
        if let exact = chords.first(where: { $0.rootPitchClass == chord.rootPitchClass && $0.minor == chord.minor }) { return exact }
        if let sameRoot = chords.first(where: { $0.rootPitchClass == chord.rootPitchClass }) { return sameRoot }
        return chords.min { a, b in
            func distance(_ candidate: HarmonyChord) -> Int {
                let delta = abs(candidate.rootPitchClass-chord.rootPitchClass)
                return min(delta,12-delta)
            }
            return distance(a) < distance(b)
        } ?? chord
    }
    public init(tonic: Int, mode: MusicalMode) {
        let scale: [Int]
        switch mode {
        case .blues, .majorPentatonic, .chromatic: scale = MusicalMode.major.intervals
        case .minorPentatonic: scale = MusicalMode.minor.intervals
        default: scale = mode.intervals
        }
        let key = min(72,max(36,tonic))
        func note(_ degree: Int) -> Int { key + scale[degree%7] + (degree/7)*12 }
        let choices = [3,0,4,1,5,2,6].compactMap { degree -> HarmonyChord? in
            let root = note(degree), third = note(degree+2)-root, fifth = note(degree+4)-root
            guard fifth == 7, third == 3 || third == 4 else { return nil }
            return HarmonyChord(root:root,minor:third == 3)
        }
        chords = choices
    }
}
