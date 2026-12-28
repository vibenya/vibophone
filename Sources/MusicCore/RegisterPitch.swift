/// One applied pitch contract for both the UI and the synth mailbox. The
/// engineered melody spans one octave below and one octave above its phrase
/// anchor, so a clearly low region cannot clamp onto the tonic of a clearly
/// high one. Posture then selects the central or the upper band. Bounds stay
/// inside AudioControls' range without hidden clipping.
public struct RegisterPitch: Equatable, Sendable {
    public let centralNote: Int
    public let octave: Int
    public var midi: Int { centralNote+octave*12 }
    public init(note: Int, octave: Int, tonic: Int = 57, preset: Bool = true) {
        let tonic = min(72,max(36,tonic))
        centralNote = preset ? min(tonic+12,max(tonic-12,note)) : min(84,max(36,note))
        self.octave = min(1,max(-1,octave))
    }

    /// Preserve pitch classes and contact ownership through octave inversions.
    /// An already in-range upper tonic stays at the ceiling rather than jumping
    /// to the bottom. Individual chord tones are never clamped into duplicates.
    public static func foldedChord(_ notes: [Int], tonic: Int = 57) -> [Int] {
        let tonic = min(72,max(36,tonic))
        return notes.map { note in
            if (tonic...tonic+12).contains(note) { return note }
            // Remainders before subtraction avoid overflow for malformed MIDI.
            let pitchClass = ((note%12-tonic%12)%12+12)%12
            return tonic+pitchClass
        }
    }
}
