import Foundation
import Synchronization

public enum BluesChord: Int, CaseIterable { case tonic, subdominant, dominant
    public var semitones: Int {
        switch self { case .tonic: 0; case .subdominant: 5; case .dominant: 7 }
    }
}
