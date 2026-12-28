import XCTest
@testable import MusicCore

final class HarmonyPresetTests: XCTestCase {
    func testAllSixFunctionsUseSelectedModeAndKeepActualVoiceCount() {
        XCTAssertEqual(HarmonyFunction.allCases.count,6)
        for mode in MusicalMode.allCases {
            for function in HarmonyFunction.allCases {
                let pair = mode.chordNotes(tonic:60,harmony:function,voices:2)
                let triad = mode.chordNotes(tonic:60,harmony:function,voices:3)
                XCTAssertEqual(pair.count,2)
                XCTAssertEqual(triad.count,3)
                XCTAssertEqual(Set(triad).count,3)
                XCTAssertEqual(mode.chordNotes(tonic:60,harmony:function,voices:4),[])
                if let legacy = function.legacy {
                    XCTAssertEqual(triad,mode.chordNotes(tonic:60,function:legacy,voices:3))
                    XCTAssertEqual(pair,mode.chordNotes(tonic:60,function:legacy,voices:2))
                }
            }
        }
        XCTAssertEqual(MusicalMode.major.chordNotes(tonic:60,harmony:.supertonic,voices:3),[62,65,69])
        XCTAssertEqual(MusicalMode.minor.chordNotes(tonic:60,harmony:.supertonic,voices:3),[62,65,68])
        XCTAssertEqual(MusicalMode.blues.chordNotes(tonic:57,harmony:.submediant,voices:3),[66,69,73])
    }

}
