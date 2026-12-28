import XCTest
@testable import MusicCore

final class PhraseFingeringTests: XCTestCase {
    // Lower-left tonic region from the two blank-field study sessions.
    private let origin = SurfacePoint(-97.5,162.5)
    func testRelativeDriftCannotLeaveSelectedOctaveAndRestStartsFromStudyRegion() {
        var e = RuleFingering()
        var p = origin
        for i in 0..<20 {
            let d = e.begin(slot:0,at:p,time:Double(i)*0.2,tonic:60,mode:.major)!
            XCTAssertTrue((60...72).contains(d.note),"Selected octave must contain every live base pitch")
            e.end(slot:0,time:Double(i)*0.2+0.05)
            p.y += 64
        }
        let next = e.begin(slot:0,at:origin,time:10,tonic:60,mode:.major)
        XCTAssertEqual(next?.note,60,"A new phrase must forget accumulated register drift")
    }
    func testShortVisualMemoryDoesNotEndSlowPhrase() {
        var c = RuleFingering.Configuration(); c.memoryDuration = 0.15; c.memoryNoteCount = 0
        var e = RuleFingering(configuration:c)
        _ = e.begin(slot:0,at:origin,time:0,tonic:60,mode:.major)
        e.end(slot:0,time:0.1)
        XCTAssertTrue(e.memories(at:0.3).isEmpty)
        XCTAssertEqual(e.begin(slot:0,at:.init(origin.x,origin.y-64),time:0.5,tonic:60,mode:.major)?.note,62,
                       "Fading a visual mark must not discard relative phrase context")
    }
    func testRepeatedSpatialRhythmicPatternCorrectsDriftWithoutWaitingForSilence() {
        var e = RuleFingering()
        // These three moves produce pitch drift under relative interpretation.
        let points = [origin,SurfacePoint(origin.x,origin.y-64),SurfacePoint(origin.x+54,origin.y-64)]
        var notes:[Int] = []
        for i in 0..<10 {
            notes.append(e.begin(slot:0,at:points[i%3],time:Double(i)*0.3,tonic:60,mode:.major)!.note)
            e.end(slot:0,time:Double(i)*0.3+0.05)
        }
        XCTAssertEqual(notes[0],60)
        XCTAssertEqual(notes[6],60,"Only after two observed cycles may the next cycle recall its first pitch")
        XCTAssertEqual(notes[9],60,"Later repeats must remain anchored to the original cycle")
    }
    func testTempoAndCadenceNeedSilenceAndNeverRetuneAHeldFinger() {
        func run(spacing: Double, lastOffset: Double, rest: Double) -> RuleFingering.Rule? {
            var configuration = RuleFingering.Configuration(); configuration.memoryNoteCount = 0; configuration.memoryDuration = 0.15
            var e = RuleFingering(configuration:configuration)
            for (i,dy) in [0.0,-64,lastOffset].enumerated() {
                _ = e.begin(slot:0,at:.init(origin.x,origin.y+dy),time:Double(i)*spacing,tonic:60,mode:.major)
                e.end(slot:0,time:Double(i)*spacing+0.05)
            }
            return e.begin(slot:0,at:origin,time:2*spacing+0.05+rest,tonic:60,mode:.major)?.rule
        }
        XCTAssertEqual(run(spacing:0.2,lastOffset:-128,rest:0.7),.phraseStart)
        XCTAssertNotEqual(run(spacing:1,lastOffset:-128,rest:0.7),.phraseStart)
        XCTAssertEqual(run(spacing:0.5,lastOffset:0,rest:0.9),.phraseStart,"Return to tonic plus a breath supports closure")
        XCTAssertNotEqual(run(spacing:0.5,lastOffset:-128,rest:0.9),.phraseStart)
        XCTAssertNotEqual(run(spacing:0.5,lastOffset:0,rest:0.1),.phraseStart,"Tonic in a running line is not an ending")
        var e = RuleFingering()
        _ = e.begin(slot:0,at:origin,time:0,tonic:60,mode:.major)
        let next = e.begin(slot:1,at:.init(origin.x,origin.y-64),time:30,tonic:60,mode:.major)
        XCTAssertEqual(next?.note,62)
        XCTAssertEqual(e.active[0]?.note,60)
        XCTAssertEqual(e.phraseNumber,1)
    }
    func testSimilarPlacesWithDifferentRhythmDoNotRecallAPattern() {
        var e = RuleFingering()
        let points = [origin,SurfacePoint(origin.x,origin.y-64),SurfacePoint(origin.x+54,origin.y-64)]
        let times = [0.0,0.3,0.6,0.9,1.05,1.2,1.35]
        for i in times.indices {
            let decision = e.begin(slot:0,at:points[i%3],time:times[i],tonic:60,mode:.major)
            XCTAssertNotEqual(decision?.rule,.patternReturn)
            e.end(slot:0,time:times[i]+0.04)
        }
    }
    func testOctaveCeilingAndHeldContactCannotAccumulateInvisibleDrift() {
        var e = RuleFingering()
        let high = SurfacePoint(136.5,-273)
        XCTAssertEqual(e.begin(slot:0,at:high,time:0,tonic:60,mode:.major)?.note,72)
        XCTAssertNil(e.move(slot:0,at:.init(high.x,high.y-200),time:0.1,tonic:60,mode:.major))
        XCTAssertEqual(e.active[0]?.point,high)
        XCTAssertEqual(e.move(slot:0,at:.init(high.x,high.y+64),time:0.2,tonic:60,mode:.major)?.note,71)
        var register = MelodicRegisterSelection()
        for index in 0...2 {
            register.select(index,enteringFromHarmony:true)
            XCTAssertEqual(register.midi(note:60,tonic:60),60+(index-1)*12)
            XCTAssertEqual(register.midi(note:72,tonic:60),72+(index-1)*12)
        }
    }
    func testInitialRegionsScaleWithSurfaceAndTranslateMajorDegreesToMinor() {
        let regions:[(Double,Double,Int)] = [(0.25,0.75,0),(0.54,0.4,5),(0.6,0.31,7),(0.85,0.08,12),(0.5,0.5,4)]
        for surface in [SurfaceSize(width:390,height:650),.init(width:320,height:450)] {
            for (x,y,offset) in regions {
                var e = RuleFingering()
                let point = SurfacePoint((x-0.5)*surface.width,(y-0.5)*surface.height)
                XCTAssertEqual(e.begin(slot:0,at:point,time:0,tonic:60,mode:.major,surface:surface)?.note,60+offset)
                e.reset()
                XCTAssertEqual(e.begin(slot:0,at:point,time:0,tonic:60,mode:.minor,surface:surface)?.note,60+(offset == 4 ? 3 : offset))
            }
        }
    }

}
