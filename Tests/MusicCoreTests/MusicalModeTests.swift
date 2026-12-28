import XCTest
@testable import MusicCore

final class MusicalModeTests: XCTestCase {
    func testCatalogHasUniqueAccessibleModesAndFinitePitchCollections() {
        XCTAssertEqual(MusicalMode.allCases.count, 11)
        XCTAssertEqual(Set(MusicalMode.allCases.map(\.intervals)).count, 11)
        XCTAssertEqual(Set(MusicalMode.allCases.map(\.id)).count, 11)
        for mode in MusicalMode.allCases {
            XCTAssertFalse(mode.accessibilityLabel.isEmpty)
            XCTAssertEqual(mode.intervals.first, 0)
            XCTAssertEqual(mode.intervals, Array(Set(mode.intervals)).sorted())
            XCTAssertTrue(mode.intervals.allSatisfy { (0..<12).contains($0) })
        }
    }

    func testEveryChromaticTonicTransposesMelodyChordsAndPreviewExactly() {
        for mode in MusicalMode.allCases {
            for root in 48...59 {
                for intended in [-12, -7, -3, 0, 3, 7, 12] {
                    XCTAssertEqual(mode.realizeInterval(from: root, intended: intended, tonic: root) - root,
                                   mode.realizeInterval(from: 57, intended: intended, tonic: 57) - 57)
                }
                for function in BluesChord.allCases {
                    XCTAssertEqual(mode.chordNotes(tonic: root, function: function, voices: 3).map { $0 - root },
                                   mode.chordNotes(tonic: 57, function: function, voices: 3).map { $0 - 57 })
                }
                XCTAssertEqual(mode.previewNotes(tonic: root).map { $0 - root }, mode.previewNotes(tonic: 57).map { $0 - 57 })
            }
        }
    }

    func testLearnedThirdAndFifthAreSensitiveToModeAndStartingDegree() {
        XCTAssertEqual(MusicalMode.major.realizeInterval(from: 60, intended: 3, tonic: 60), 64)
        XCTAssertEqual(MusicalMode.minor.realizeInterval(from: 60, intended: 3, tonic: 60), 63)
        XCTAssertEqual(MusicalMode.major.realizeInterval(from: 64, intended: 3, tonic: 60), 67)
        XCTAssertEqual(MusicalMode.minor.realizeInterval(from: 63, intended: -3, tonic: 60), 60)
        XCTAssertEqual(MusicalMode.locrian.realizeInterval(from: 60, intended: 7, tonic: 60), 66)
        XCTAssertEqual(MusicalMode.lydian.realizeInterval(from: 60, intended: 5, tonic: 60), 66)
    }

    func testDirectionalIntentAndExactOctavesSurviveEveryMode() {
        for mode in MusicalMode.allCases {
            for note in 36...84 {
                for interval in [-24, -12, 0, 12, 24] {
                    XCTAssertEqual(mode.realizeInterval(from: note, intended: interval, tonic: 57), note + interval)
                }
                for interval in 1...11 {
                    let higher = mode.realizeInterval(from: note, intended: interval, tonic: 57)
                    let lower = mode.realizeInterval(from: note, intended: -interval, tonic: 57)
                    XCTAssertGreaterThan(higher, note)
                    XCTAssertLessThan(lower, note)
                    XCTAssertTrue(mode.intervals.contains(((higher - 57) % 12 + 12) % 12))
                    XCTAssertTrue(mode.intervals.contains(((lower - 57) % 12 + 12) % 12))
                }
            }
        }
    }

    func testDiatonicTriadsUseModeTonesAndOnlyActualVoiceCount() {
        for mode in MusicalMode.allCases where mode != .blues {
            for function in BluesChord.allCases {
                let triad = mode.chordNotes(tonic: 60, function: function, voices: 3)
                let dyad = mode.chordNotes(tonic: 60, function: function, voices: 2)
                XCTAssertEqual(triad.count, 3)
                XCTAssertEqual(dyad, [triad[0], triad[2]])
                XCTAssertTrue(triad.allSatisfy { mode.harmonyIntervals.contains(($0 - 60) % 12) })
                XCTAssertTrue(mode.chordNotes(tonic: 60, function: function, voices: 4).isEmpty)
            }
        }
        XCTAssertEqual(MusicalMode.minor.chordNotes(tonic: 60, function: .dominant, voices: 3), [67, 70, 74])
        XCTAssertEqual(MusicalMode.locrian.chordNotes(tonic: 60, function: .tonic, voices: 3), [60, 63, 66])
    }

    func testSparseMelodyUsesExplicitParentHarmonyAndBluesKeepsInstalledPalette() {
        XCTAssertEqual(MusicalMode.majorPentatonic.harmonyIntervals, MusicalMode.major.intervals)
        XCTAssertEqual(MusicalMode.minorPentatonic.harmonyIntervals, MusicalMode.minor.intervals)
        XCTAssertEqual(MusicalMode.majorPentatonic.chordNotes(tonic: 57, function: .subdominant, voices: 3), [62, 66, 69])
        XCTAssertEqual(MusicalMode.blues.chordNotes(tonic: 57, function: .tonic, voices: 3), [57, 61, 67])
        XCTAssertEqual(MusicalMode.blues.chordNotes(tonic: 57, function: .dominant, voices: 2), [64, 74])
        for function in BluesChord.allCases {
            XCTAssertTrue(MusicalMode.blues.chordNotes(tonic: 57, function: function, voices: 3)
                .allSatisfy { MusicalMode.blues.harmonyIntervals.contains(($0 - 57) % 12) })
        }
    }

    func testPreviewRevealsEveryScaleToneWithoutGeneratingAPhrase() {
        for mode in MusicalMode.allCases {
            XCTAssertEqual(mode.previewNotes(tonic: 57), mode.intervals.map { 57 + $0 } + [69])
        }
    }

    func testModePersistenceRetainsStableIdentity() throws {
        for mode in MusicalMode.allCases {
            XCTAssertEqual(try JSONDecoder().decode(MusicalMode.self, from: JSONEncoder().encode(mode)), mode)
        }
    }
}
