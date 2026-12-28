import XCTest
@testable import MusicCore

final class RuleFingeringTests: XCTestCase {
    private func p(_ x: Double, _ y: Double) -> SurfacePoint { .init(x-97.5,y+162.5) }
    func testReleasedRepeatTargetStaysVisibleBesideAnotherHeldFinger() {
        var e = RuleFingering()
        _ = e.begin(slot:0,at:p(0,0),time:0,tonic:60,mode:.major)
        XCTAssertEqual(e.memories(at:0).map(\.note),[60])
        _ = e.begin(slot:1,at:p(0,-64),time:0.2,tonic:60,mode:.major)
        e.end(slot:1,time:0.3)
        XCTAssertEqual(e.active[0]?.note,60)
        XCTAssertEqual(e.memories(at:0.8).first(where: { $0.note == 62 })?.note,62,"B remains a visible repeat target while A is held")
        XCTAssertEqual(e.memories(at:0.8).first(where: { $0.note == 62 })?.point,p(0,-64))
        XCTAssertEqual(e.memories(at:20).count,1,"Only the held note survives the fade")
        let next = e.begin(slot:1,at:p(0,-64),time:1.6,tonic:60,mode:.major)
        XCTAssertEqual(next?.rule,.repeatNote,"A fading mark does not end a phrase while another finger is held")
    }

    func testRestEndsPhraseAndReseedsFromRegionInsteadOfLastPitch() throws {
        var engine = RuleFingering()
        XCTAssertEqual(engine.begin(slot:0,at:p(0,0),time:0,tonic:60,mode:.major)?.note,60)
        engine.end(slot:0,time:0.1,cancelled:false)
        XCTAssertEqual(engine.begin(slot:0,at:p(15,0),time:0.5,tonic:60,mode:.major)?.rule,.repeatNote)
        engine.end(slot:0,time:0.6,cancelled:false)
        XCTAssertEqual(engine.begin(slot:0,at:p(15,-64),time:0.8,tonic:60,mode:.major)?.note,62)
        engine.end(slot:0,time:0.9,cancelled:false)
        XCTAssertEqual(engine.memories(at:1.3).count,2)
        XCTAssertTrue(engine.memories(at:20).isEmpty)
        let resumed = try XCTUnwrap(engine.begin(slot:0,at:p(-200,200),time:2.5,tonic:60,mode:.major))
        XCTAssertEqual(resumed.note,60)
        XCTAssertEqual(resumed.rule,.phraseStart)
    }

    func testRememberedPlacesWinWhileNewPlacesAllowRelativeChromaticNotes() {
        var e = RuleFingering()
        func tap(_ point: SurfacePoint, _ t: Double) -> Int? {
            let note = e.begin(slot:0,at:point,time:t,tonic:60,mode:.major)?.note
            e.end(slot:0,time:t+0.05,cancelled:false)
            return note
        }
        XCTAssertEqual(tap(p(0,0),0),60)
        XCTAssertEqual(tap(p(0,-64),0.2),62)
        XCTAssertEqual(tap(p(54,-64),0.4),63,"Lateral motion may intentionally leave the scale")
        XCTAssertEqual(tap(p(54,0),0.6),62)
        XCTAssertEqual(tap(p(0,0),0.8),60,"A visible C must still be C after other notes")
        XCTAssertEqual(tap(p(0,-192),1),65,"Larger displacement spans several scale steps")
    }

    func testHeldFingersKeepIndependentOriginsAndJitterCannotCreep() {
        var e = RuleFingering()
        _ = e.begin(slot:0,at:p(0,0),time:0,tonic:60,mode:.major)
        XCTAssertEqual(e.begin(slot:1,at:p(0,-128),time:0.2,tonic:60,mode:.major)?.note,64)
        XCTAssertNil(e.move(slot:0,at:p(0,-15),time:0.3,tonic:60,mode:.major))
        XCTAssertNil(e.move(slot:0,at:p(0,-25),time:0.4,tonic:60,mode:.major))
        XCTAssertEqual(e.move(slot:0,at:p(0,-35),time:0.5,tonic:60,mode:.major)?.note,62)
        XCTAssertEqual(e.active[1]?.note,64)
        e.end(slot:1,time:0.6,cancelled:false)
        XCTAssertEqual(e.memories(at:20).first(where: { $0.note == 62 })?.note,62,"Ending another contact cannot expire the current held anchor")
        e.end(slot:0,time:20,cancelled:false)
        XCTAssertEqual(e.memories(at:20.5).first(where: { $0.note == 62 })?.opacity,0.95)
    }

    func testOverlappingNearSimultaneousContactsUsePreChordAnchorInEitherOrder() {
        func chord(_ order: [Int], seeded: Bool) -> [Int:Int] {
            var e = RuleFingering()
            if seeded {
                _ = e.begin(slot:2,at:p(0,0),time:0,tonic:60,mode:.major)
                e.end(slot:2,time:0.1,cancelled:false)
            }
            let points = [p(0,-64),p(54,0)]
            for (index,slot) in order.enumerated() {
                _ = e.begin(slot:slot,at:points[slot],time:0.2+Double(index)*0.01,tonic:60,mode:.major)
            }
            return e.active.mapValues(\.note)
        }
        for seeded in [false,true] {
            XCTAssertEqual(chord([0,1],seeded:seeded),seeded ? [0:62,1:61] : [0:60,1:60])
            XCTAssertEqual(chord([1,0],seeded:seeded),seeded ? [0:62,1:61] : [0:60,1:60])
        }
        var e = RuleFingering()
        _ = e.begin(slot:0,at:p(0,0),time:0,tonic:60,mode:.major)
        e.end(slot:0,time:0.001,cancelled:false)
        XCTAssertEqual(e.begin(slot:0,at:p(0,-64),time:0.01,tonic:60,mode:.major)?.note,62)
        // A separate sustained finger must not merge two successive taps into a chord.
        e.end(slot:0,time:0.02,cancelled:false)
        _ = e.begin(slot:2,at:p(0,-64),time:0.2,tonic:60,mode:.major)
        XCTAssertEqual(e.begin(slot:0,at:p(54,-64),time:0.4,tonic:60,mode:.major)?.note,63)
        e.end(slot:0,time:0.41,cancelled:false)
        XCTAssertEqual(e.begin(slot:0,at:p(54,0),time:0.42,tonic:60,mode:.major)?.note,62)
    }

    func testConfigurationChangesEveryGestureRuleWithoutChangingHeldPitch() {
        func second(_ config: RuleFingering.Configuration, _ point: SurfacePoint) -> Int? {
            var e = RuleFingering(configuration:config)
            _ = e.begin(slot:0,at:p(0,0),time:0,tonic:60,mode:.major)
            e.end(slot:0,time:0.01,cancelled:false)
            return e.begin(slot:0,at:point,time:0.2,tonic:60,mode:.major)?.note
        }
        let standard = RuleFingering.Configuration()
        var c = standard; c.repeatRadius = 45
        XCTAssertEqual(second(standard,p(35,0)),61)
        XCTAssertEqual(second(c,p(35,0)),60)
        c = standard; c.degreeDistance = 32
        XCTAssertEqual(second(c,p(0,-64)),64)
        c = standard; c.semitoneDistance = 28
        XCTAssertEqual(second(c,p(56,0)),62)
        c = standard; c.verticalBias = 2
        XCTAssertEqual(second(standard,p(54,-50)),62)
        XCTAssertEqual(second(c,p(54,-50)),61)
        c = standard; c.memoryDuration = 0.15
        XCTAssertEqual(second(c,p(0,-64)),62,"Visual memory is independent of pitch context")
        var e = RuleFingering()
        _ = e.begin(slot:0,at:p(0,0),time:0,tonic:60,mode:.major)
        c = standard; c.dragThreshold = 70
        e.configuration = c
        XCTAssertEqual(e.active[0]?.note,60)
        XCTAssertNil(e.move(slot:0,at:p(0,-64),time:0.1,tonic:60,mode:.major))
        XCTAssertEqual(e.move(slot:0,at:p(0,-71),time:0.2,tonic:60,mode:.major)?.note,62)
    }

    func testConfigurationDecodeClampsUnsafeValuesAndResetPreservesSettings() throws {
        let json = Data(#"{"memoryDuration":-1,"repeatRadius":10000,"dragThreshold":0,"degreeDistance":-40,"semitoneDistance":1,"verticalBias":999}"#.utf8)
        let c = try JSONDecoder().decode(RuleFingering.Configuration.self,from:json)
        XCTAssertTrue(c.valid)
        XCTAssertEqual(c.memoryDuration,0.15)
        XCTAssertEqual(c.repeatRadius,60)
        XCTAssertEqual(c.dragThreshold,16)
        XCTAssertEqual(c.degreeDistance,32)
        XCTAssertEqual(c.semitoneDistance,28)
        XCTAssertEqual(c.verticalBias,2)
        var e = RuleFingering(configuration:c)
        e.configuration.repeatRadius = .nan
        XCTAssertTrue(e.configuration.valid)
        _ = e.begin(slot:0,at:p(0,0),time:0,tonic:60,mode:.major)
        let saved = e.configuration
        e.reset()
        XCTAssertEqual(e.configuration,saved)
        XCTAssertEqual(e.state(at:0),.beginning)
        XCTAssertTrue(e.active.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(RuleFingering.Configuration.self,from:Data("{}".utf8)),.init())
    }

    func testInvalidInputsCannotCreateNotesOrReleaseHeldContacts() {
        var e = RuleFingering()
        XCTAssertNil(e.begin(slot:0,at:p(.nan,0),time:0,tonic:60,mode:.major))
        XCTAssertNil(e.begin(slot:0,at:p(0,0),time:.infinity,tonic:60,mode:.major))
        XCTAssertNil(e.begin(slot:-1,at:p(0,0),time:0,tonic:60,mode:.major))
        XCTAssertEqual(e.state(at:0),.beginning)
        _ = e.begin(slot:0,at:p(230,-450),time:1,tonic:Int.max,mode:.major)
        XCTAssertNil(e.begin(slot:0,at:p(284,-450),time:2,tonic:Int.max,mode:.major))
        XCTAssertNil(e.move(slot:0,at:p(0,-64),time:0.5,tonic:60,mode:.major))
        e.end(slot:0,time:0.5,cancelled:false)
        XCTAssertEqual(e.active[0]?.note,100)
        XCTAssertNil(e.move(slot:0,at:p(284,-450),time:2,tonic:Int.max,mode:.major))
        XCTAssertEqual(e.active[0]?.point,p(230,-450),"Range clamping cannot creep the origin")
        XCTAssertTrue(e.memories(at:0).isEmpty,"Future marks cannot appear in earlier queries")
    }

    func testCancelledLatestFingerRestoresHeldAnchorWithoutRetuningIt() {
        var e = RuleFingering()
        _ = e.begin(slot:0,at:p(0,0),time:0,tonic:60,mode:.major)
        _ = e.begin(slot:1,at:p(0,-64),time:0.2,tonic:60,mode:.major)
        e.end(slot:1,time:0.3,cancelled:true)
        XCTAssertEqual(e.active[0]?.note,60)
        XCTAssertEqual(e.active[0]?.note,60)
        e.end(slot:0,time:10,cancelled:true)
        XCTAssertFalse(e.memories(at:10).isEmpty,"Actually sounded notes remain after cancellation")
        XCTAssertTrue(e.active.isEmpty)
    }

    func testNewPhraseChordUsesSpatialSeedWithoutRetuningHeldContact() {
        var e = RuleFingering()
        _ = e.begin(slot:0,at:p(0,0),time:0,tonic:60,mode:.major)
        e.end(slot:0,time:0.1,cancelled:false)
        XCTAssertEqual(e.begin(slot:0,at:p(0,0),time:2,tonic:60,mode:.major)?.note,60)
        XCTAssertEqual(e.begin(slot:1,at:p(0,-64),time:2.1,tonic:60,mode:.major)?.note,62)
        XCTAssertEqual(e.begin(slot:2,at:p(54,-64),time:2.2,tonic:60,mode:.major)?.note,63)
        XCTAssertEqual(e.active[0]?.note,60)
    }
}
