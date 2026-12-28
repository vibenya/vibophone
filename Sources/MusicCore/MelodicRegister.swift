/// A single instrument's explicit register choice. Phone posture never changes
/// this state; a repeated tap is the only way to open its upper octave.
public struct MelodicRegisterSelection: Equatable, Sendable {
    public private(set) var index = 1
    public private(set) var upperOctave = false
    public var octave: Int { index - 1 + (upperOctave ? 1 : 0) }
    public init() {}
    public mutating func select(_ index: Int, enteringFromHarmony: Bool = false) {
        guard (0...2).contains(index) else { return }
        upperOctave = index == self.index && !enteringFromHarmony ? !upperOctave : false
        self.index = index
    }
    /// Fingering owns the tonic-to-upper-tonic base range; this explicit choice
    /// transposes it by octaves, bounded only by the synth hardware range.
    public func midi(note: Int, tonic: Int) -> Int {
        min(100,max(24,note + octave * 12))
    }
}
