/// The initial, deliberately finite mode catalog: seven diatonic modes plus
/// major/minor pentatonic and the six-note minor Blues scale. Major represents
/// Ionian and minor represents Aeolian, so neither appears twice. These are not
/// all possible musical scales. Names are accessibility metadata; the visual
/// settings surface can communicate these choices through symbols and preview.
public enum MusicalMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case major, minor, majorPentatonic, minorPentatonic, blues
    case dorian, phrygian, lydian, mixolydian, locrian
    /// Every semitone; the tonic still names the key. Harmony borrows major.
    case chromatic

    /// The lattice keyboard offers only these; the rest remain readable from
    /// stored settings and in harmony tests.
    public static let playable: [Self] = [.major, .minor]
    public var id: String { rawValue }
    public var accessibilityLabel: String {
        switch self {
        case .major: "Major (Ionian)"
        case .minor: "Natural minor (Aeolian)"
        case .majorPentatonic: "Major pentatonic"
        case .minorPentatonic: "Minor pentatonic"
        case .blues: "Blues"
        case .dorian: "Dorian"
        case .phrygian: "Phrygian"
        case .lydian: "Lydian"
        case .mixolydian: "Mixolydian"
        case .locrian: "Locrian"
        case .chromatic: "Chromatic"
        }
    }
    /// Accessibility-only convenience alias, not requested visible copy.
    public var label: String { accessibilityLabel }

    /// Allowed melodic pitch classes relative to the independently chosen tonic.
    public var intervals: [Int] {
        switch self {
        case .major: [0, 2, 4, 5, 7, 9, 11]
        case .minor: [0, 2, 3, 5, 7, 8, 10]
        case .majorPentatonic: [0, 2, 4, 7, 9]
        case .minorPentatonic: [0, 3, 5, 7, 10]
        case .blues: [0, 3, 5, 6, 7, 10]
        case .dorian: [0, 2, 3, 5, 7, 9, 10]
        case .phrygian: [0, 1, 3, 5, 7, 8, 10]
        case .lydian: [0, 2, 4, 6, 7, 9, 11]
        case .mixolydian: [0, 2, 4, 5, 7, 9, 10]
        case .locrian: [0, 1, 3, 5, 6, 8, 10]
        case .chromatic: Array(0..<12)
        }
    }

    /// Harmonic and melodic vocabularies are intentionally distinct for sparse
    /// collections. Pentatonic harmony uses the corresponding parent major or
    /// natural minor scale, allowing actual I/IV/V even when a root (major IV)
    /// or chord tone is absent from the five-note melody. Blues preserves the
    /// installed instrument's I7/IV7/V7 palette; its union is exposed here, rather
    /// than pretending dominant thirds/sevenths belong to the minor Blues scale.
    public var harmonyIntervals: [Int] {
        switch self {
        case .majorPentatonic, .chromatic: Self.major.intervals
        case .minorPentatonic: Self.minor.intervals
        case .blues: [0, 2, 3, 4, 5, 7, 9, 10, 11]
        default: intervals
        }
    }

    private var degreeIntervals: [Int] {
        switch self {
        case .majorPentatonic, .chromatic: Self.major.intervals
        case .minorPentatonic, .blues: Self.minor.intervals
        default: intervals
        }
    }

    /// Realizes a performed interval relationship, never a generated next note.
    /// The learned minor-third/fifth/octave references name diatonic distances:
    /// ±3 becomes a local third, ±7 a local fifth, ±12 an exact octave. Interpolated
    /// semitone references occupy adjacent distance bands: 1...2 second, 3...4
    /// third, 5 fourth, 6...7 fifth, 8...9 sixth, 10...11 seventh. Additional octaves
    /// retain their size. This is a mode interpretation of learned relationships,
    /// not a claim that a major third always measures three semitones.
    ///
    /// Sparse scales use their parent degrees then the nearest allowed melody
    /// tone. A supplied direction always stays strict; zero repeats. Exact octave
    /// gestures preserve the starting pitch class even if the previous note was
    /// chromatic. Register limits remain the caller's responsibility. Parameters
    /// outside a generous musical range fail unchanged instead of overflowing.
    public func realizeInterval(from note: Int, intended: Int, tonic: Int = 57) -> Int {
        guard (-1_024...1_024).contains(note), (-1_024...1_024).contains(tonic),
              (-127...127).contains(intended) else { return note }
        guard intended != 0 else { return note }
        if intended % 12 == 0 { return note + intended }
        let direction = intended > 0 ? 1 : -1
        let magnitude = abs(intended)
        let remainder = magnitude % 12
        let steps: Int
        switch remainder {
        case 1...2: steps = 1
        case 3...4: steps = 2
        case 5: steps = 3
        case 6...7: steps = 4
        case 8...9: steps = 5
        default: steps = 6
        }
        let degrees = degreeIntervals
        let sourceOctave = Self.floorDivision(note - tonic, by: 12)
        var sourceDegree = sourceOctave * 7
        var sourceDistance = Int.max
        for octave in (sourceOctave - 1)...(sourceOctave + 1) {
            for index in degrees.indices {
                let candidate = tonic + octave * 12 + degrees[index]
                let distance = abs(candidate - note)
                if distance < sourceDistance {
                    sourceDistance = distance
                    sourceDegree = octave * 7 + index
                }
            }
        }
        let targetDegree = sourceDegree + direction * (magnitude / 12 * 7 + steps)
        let targetOctave = Self.floorDivision(targetDegree, by: 7)
        let target = tonic + targetOctave * 12 + degrees[targetDegree - targetOctave * 7]
        let melody = intervals
        let centerOctave = Self.floorDivision(target - tonic, by: 12)
        var best = note + direction
        var bestDistance = Int.max
        for octave in (centerOctave - 2)...(centerOctave + 2) {
            for pitchClass in melody {
                let candidate = tonic + octave * 12 + pitchClass
                guard (candidate - note) * direction > 0 else { continue }
                let distance = abs(candidate - target)
                if distance < bestDistance || (distance == bestDistance && (candidate - best) * direction > 0) {
                    bestDistance = distance
                    best = candidate
                }
            }
        }
        return best
    }

    /// Learned shape identity selects I/IV/V; actual contact count selects the
    /// voicing. No extra fourth voice, progression or timing is synthesized.
    /// Diatonic modes use their own root/third/fifth triads (two fingers omit the
    /// third). Blues keeps root/major-third/minor-seventh, or root/minor-seventh.
    public func chordNotes(tonic: Int = 57, function: BluesChord, voices: Int) -> [Int] {
        guard (2...3).contains(voices), (-1_024...1_024).contains(tonic) else { return [] }
        if self == .blues {
            let root = tonic + function.semitones
            return voices == 2 ? [root, root + 10] : [root, root + 4, root + 10]
        }
        let rootDegree: Int
        switch function {
        case .tonic: rootDegree = 0
        case .subdominant: rootDegree = 3
        case .dominant: rootDegree = 4
        }
        let harmony = harmonyIntervals
        func pitch(_ degree: Int) -> Int { tonic + degree / 7 * 12 + harmony[degree % 7] }
        return voices == 2 ? [pitch(rootDegree), pitch(rootDegree + 4)] :
            [pitch(rootDegree), pitch(rootDegree + 2), pitch(rootDegree + 4)]
    }

    /// Ordered audition of the available pitches. Playback timing and the short
    /// concluding chord preview belong to the settings surface, outside this
    /// pure definition. This does not affect live performance or stored PCM.
    public func previewNotes(tonic: Int = 57) -> [Int] {
        guard (-1_024...1_024).contains(tonic) else { return [] }
        return intervals.map { tonic + $0 } + [tonic + 12]
    }

    private static func floorDivision(_ value: Int, by divisor: Int) -> Int {
        let quotient = value / divisor
        return value % divisor < 0 ? quotient - 1 : quotient
    }
}
