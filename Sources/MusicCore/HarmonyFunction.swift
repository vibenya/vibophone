import Foundation

/// Stable shape identities. Quality is realized by the selected mode, rather
/// than inferred from finger count. The first three raw values preserve v2.
public enum HarmonyFunction: Int, CaseIterable, Codable, Sendable {
    case tonic, subdominant, dominant, supertonic, submediant, mediant
    public var degree: Int {
        switch self {
        case .tonic: return 0
        case .subdominant: return 3
        case .dominant: return 4
        case .supertonic: return 1
        case .submediant: return 5
        case .mediant: return 2
        }
    }
    public var legacy: BluesChord? { BluesChord(rawValue: rawValue) }
    public init(_ legacy: BluesChord) { self = Self(rawValue:legacy.rawValue)! }
}

extension MusicalMode {
    /// I/IV/V keep their existing Blues voicings. Additional Blues ii/vi/iii
    /// use the major parent's minor triads (A: Bm/F#m/C#m). Other modes derive
    /// all six triads from their diatonic vocabulary; pentatonics use the parent.
    public func chordNotes(tonic: Int = 57, harmony: HarmonyFunction, voices: Int) -> [Int] {
        guard (2...3).contains(voices), (-1_024...1_024).contains(tonic) else { return [] }
        if let legacy = harmony.legacy { return chordNotes(tonic:tonic,function:legacy,voices:voices) }
        let scale = self == .blues ? MusicalMode.major.intervals : harmonyIntervals
        func pitch(_ degree: Int) -> Int { tonic + degree/7*12 + scale[degree%7] }
        let root = harmony.degree
        return voices == 2 ? [pitch(root),pitch(root+4)] : [pitch(root),pitch(root+2),pitch(root+4)]
    }
}
