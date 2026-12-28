import Foundation

extension MusicalMode {
    /// A compact tonic label, not a claim that every unnamed mode is major.
    /// Natural minor and minor pentatonic have an unambiguous conventional m.
    /// The other modes retain their own audible/interval identity in the chooser.
    public func keyLabel(tonicPitchClass: Int) -> String {
        let root = ["C","C♯","D","E♭","E","F","F♯","G","A♭","A","B♭","B"][(tonicPitchClass%12+12)%12]
        return root + ([Self.minor,.minorPentatonic].contains(self) ? "m" : "")
    }
}
