import XCTest
@testable import MusicCore

final class KeyLabelTests: XCTestCase {
    func testCompactKeyOnlyUsesMinorSuffixWhereModeIsUnambiguous() {
        XCTAssertEqual(MusicalMode.major.keyLabel(tonicPitchClass:0),"C")
        XCTAssertEqual(MusicalMode.minor.keyLabel(tonicPitchClass:9),"Am")
        XCTAssertEqual(MusicalMode.minorPentatonic.keyLabel(tonicPitchClass:3),"E♭m")
        XCTAssertEqual(MusicalMode.blues.keyLabel(tonicPitchClass:9),"A")
        XCTAssertEqual(MusicalMode.dorian.keyLabel(tonicPitchClass:2),"D")
        for mode in MusicalMode.allCases {
            for tonic in 0..<12 { XCTAssertFalse(mode.keyLabel(tonicPitchClass:tonic).isEmpty) }
        }
    }
}
