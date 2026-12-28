import XCTest
@testable import MusicCore

final class NoteMemoryTests: XCTestCase {
    func testThreeDifferentNotesCanBeRecalledAfterPauseWithoutGrowingTheSeries() {
        var e = RuleFingering()
        let points = [SurfacePoint(-97.5,162.5),SurfacePoint(-97.5,98.5),SurfacePoint(-43.5,98.5)]
        for (i,p) in points.enumerated() {
            _ = e.begin(slot:0,at:p,time:Double(i)*0.3,tonic:60,mode:.major)
            e.end(slot:0,time:Double(i)*0.3+0.05)
        }
        // In build 54 this is interpreted as a new spatial seed, not the C# played here.
        XCTAssertEqual(e.begin(slot:0,at:points[2],time:3,tonic:60,mode:.major)?.note,63)
        e.end(slot:0,time:3.05)
        XCTAssertEqual(e.begin(slot:0,at:points[0],time:4,tonic:60,mode:.major)?.note,60)
        e.end(slot:0,time:4.05)
        XCTAssertEqual(e.begin(slot:0,at:points[1],time:5,tonic:60,mode:.major)?.note,62)
    }
    func testDistinctNoteCapacityDoesNotCountRepeatsAndOldSettingsGainFadeDuration() throws {
        var c = RuleFingering.Configuration(); c.memoryNoteCount = 2
        var e = RuleFingering(configuration:c)
        let points = [SurfacePoint(-97.5,162.5),SurfacePoint(-97.5,98.5),SurfacePoint(-43.5,98.5)]
        for (i,index) in [0,1,1,2,2].enumerated() {
            _ = e.begin(slot:0,at:points[index],time:Double(i)*0.3,tonic:60,mode:.major)
            e.end(slot:0,time:Double(i)*0.3+0.05)
        }
        XCTAssertEqual(Set(e.memories(at:1.3).map(\.note)),[62,63],"Only two distinct pitches fit the configured capacity")
        _ = e.begin(slot:0,at:.init(points[1].x+15,points[1].y),time:2,tonic:60,mode:.major)
        e.end(slot:0,time:2.1)
        XCTAssertEqual(e.memories(at:3).first(where: { $0.note == 62 })?.point,points[1],"Edge repeats must not walk the promised centre")
        XCTAssertEqual(e.memories(at:3).count,2)
        let migrated = try JSONDecoder().decode(RuleFingering.Configuration.self,from:Data(#"{"memoryDuration":1.2,"memoryNoteCount":10}"#.utf8))
        XCTAssertEqual(migrated.memoryNoteCount,10)
        XCTAssertEqual(migrated.memoryFadeDuration,10,"Old short-tail settings must not shorten the new fade")
        c.memoryNoteCount = 100; XCTAssertEqual(c.clamped.memoryNoteCount,10)
        c.memoryNoteCount = -3; XCTAssertEqual(c.clamped.memoryNoteCount,0)
        c.memoryFadeDuration = .nan; XCTAssertEqual(c.clamped.memoryFadeDuration,10)
    }
    func testTimeOnlyMemoryStartsOnReleaseAndResetClearsEveryTarget() {
        var c = RuleFingering.Configuration(); c.memoryNoteCount = 0; c.memoryDuration = 0.5
        var e = RuleFingering(configuration:c)
        _ = e.begin(slot:0,at:.init(0,0),time:0,tonic:60,mode:.major)
        XCTAssertEqual(e.memories(at:20).count,1,"Held pitch must not lose its target")
        e.end(slot:0,time:20)
        XCTAssertEqual(e.memories(at:20.25).first?.opacity,0.5)
        XCTAssertTrue(e.memories(at:20.5).isEmpty)
        e.reset()
        XCTAssertTrue(e.memories(at:21).isEmpty)
    }
    func testEveryVisibleCentreRecallsItsOwnPitchDespiteOtherHeldNotes() {
        var e = RuleFingering()
        let a = SurfacePoint(-97.5,162.5)
        _ = e.begin(slot:0,at:a,time:0,tonic:60,mode:.major)
        _ = e.begin(slot:1,at:.init(a.x,a.y-64),time:0.2,tonic:60,mode:.major)
        e.end(slot:1,time:0.3)
        _ = e.begin(slot:1,at:.init(a.x+54,a.y-64),time:0.4,tonic:60,mode:.major)
        e.end(slot:1,time:0.5)
        let targets = e.memories(at:3)
        XCTAssertEqual(targets.count,3)
        for (i,target) in targets.enumerated() {
            let time = 3+Double(i)
            XCTAssertEqual(e.begin(slot:1,at:target.point,time:time,tonic:60,mode:.major)?.note,target.note)
            XCTAssertEqual(e.active[0]?.note,60,"Recall cannot retune the first finger")
            e.end(slot:1,time:time+0.1)
        }
    }

    func testHeldTargetRemainsPlayableWhenSamePitchWasPlayedAtAnotherPlace() {
        var e = RuleFingering()
        let a = SurfacePoint(-97.5,162.5)
        _ = e.begin(slot:0,at:a,time:0,tonic:60,mode:.major)
        // Downward motion at the octave floor sounds the same C elsewhere.
        XCTAssertEqual(e.begin(slot:1,at:.init(a.x,a.y+64),time:0.2,tonic:60,mode:.major)?.note,60)
        XCTAssertEqual(e.memories(at:0.3).count,1,"One remembered pitch, despite two fingers")
        XCTAssertEqual(e.begin(slot:2,at:a,time:0.4,tonic:60,mode:.major)?.note,60,
                       "The first finger's still-visible held pad must retain its note")
    }

    func testDisplayedHeldPositionRecallsPitchEvenBelowDragThreshold() {
        var e = RuleFingering()
        let origin = SurfacePoint(-97.5,162.5), displayed = SurfacePoint(-67.5,162.5)
        _ = e.begin(slot:0,at:origin,time:0,tonic:60,mode:.major)
        XCTAssertNil(e.move(slot:0,at:displayed,time:0.1,tonic:60,mode:.major))
        XCTAssertEqual(e.active[0]?.point,origin,"Pitch origin must not creep on subthreshold motion")
        XCTAssertEqual(e.begin(slot:1,at:displayed,time:0.2,tonic:60,mode:.major)?.note,60,
                       "The visible held pad moved 30 pt, beyond recall radius but below the pitch threshold")
    }

    func testRetainedTargetsFadeAwayAndRepeatingRefreshesOnlyThatPitch() {
        var e = RuleFingering()
        let a = SurfacePoint(-97.5,162.5), b = SurfacePoint(-97.5,98.5)
        _ = e.begin(slot:0,at:a,time:0,tonic:60,mode:.major)
        e.end(slot:0,time:0.1)
        _ = e.begin(slot:0,at:b,time:0.2,tonic:60,mode:.major)
        e.end(slot:0,time:0.3)
        XCTAssertEqual(e.memories(at:5.1).first(where: { $0.note == 60 })?.opacity ?? -1,0.5,accuracy:0.0001)
        XCTAssertEqual(e.begin(slot:0,at:a,time:6,tonic:60,mode:.major)?.note,60)
        e.end(slot:0,time:6.1)
        XCTAssertEqual(e.memories(at:10.5).map(\.note),[60],"Only the refreshed note survives")
        XCTAssertTrue(e.memories(at:16.2).isEmpty,"Count limits capacity; it must not pin notes forever")
    }

    func testSlideLeavesOnlyItsEndpointWhilePreservingEarlierNotesAndOtherFingers() {
        var e = RuleFingering()
        let a = SurfacePoint(-97.5,162.5)
        _ = e.begin(slot:0,at:a,time:0,tonic:60,mode:.major)
        e.end(slot:0,time:0.1)
        _ = e.begin(slot:0,at:.init(a.x,a.y-64),time:0.2,tonic:60,mode:.major)
        e.end(slot:0,time:0.3)
        // Reuse C for a slide; its earlier, separate attack remains in history.
        _ = e.begin(slot:0,at:a,time:0.4,tonic:60,mode:.major)
        XCTAssertEqual(e.move(slot:0,at:.init(a.x,a.y-128),time:0.5,tonic:60,mode:.major)?.note,64)
        XCTAssertEqual(e.move(slot:0,at:.init(a.x,a.y-192),time:0.6,tonic:60,mode:.major)?.note,65)
        XCTAssertEqual(Set(e.memories(at:0.6).map(\.note)),[60,62,65],"The intermediate E is not an attacked note")
        let endpoint = SurfacePoint(a.x,a.y-222)
        XCTAssertNil(e.move(slot:0,at:endpoint,time:0.65,tonic:60,mode:.major))
        e.end(slot:0,time:0.7)
        XCTAssertEqual(Set(e.memories(at:0.8).map(\.note)),[60,62,65])
        XCTAssertEqual(e.memories(at:0.8).first(where: { $0.note == 65 })?.point,endpoint,"A slide stops at the actual finger endpoint, even below the last pitch threshold")
        _ = e.begin(slot:1,at:a,time:0.9,tonic:60,mode:.major)
        _ = e.begin(slot:0,at:.init(a.x,a.y-192),time:1,tonic:60,mode:.major)
        _ = e.move(slot:0,at:.init(a.x,a.y-256),time:1.1,tonic:60,mode:.major)
        XCTAssertEqual(e.active[1]?.note,60)
        XCTAssertEqual(e.begin(slot:2,at:a,time:1.2,tonic:60,mode:.major)?.note,60)
    }

    func testReleasePositionFinishesSlideWithoutChangingPitchOrMovingRepeatedTapCentre() {
        var e = RuleFingering()
        let start = SurfacePoint(-97.5,162.5), lastMove = SurfacePoint(-97.5,98.5)
        let release = SurfacePoint(97.5,0)
        _ = e.begin(slot:0,at:start,time:0,tonic:60,mode:.major)
        XCTAssertEqual(e.move(slot:0,at:lastMove,time:0.2,tonic:60,mode:.major)?.note,62)
        e.end(slot:0,at:release,time:0.3)
        XCTAssertEqual(e.memories(at:0.4).first?.point,release,"The release event can arrive beyond the last move event")
        XCTAssertEqual(e.memories(at:0.4).map(\.note),[62],"Finishing does not invent a new pitch")
        _ = e.begin(slot:0,at:release,time:1,tonic:60,mode:.major)
        e.end(slot:0,at:.init(release.x+15,release.y),time:1.1)
        XCTAssertEqual(e.memories(at:1.2).first?.point,release,"A repeated tap must not move its remembered centre")
    }

    func testDefaultMemoryKeepsTenDistinctPitchesAndDecodesOldMissingCount() throws {
        let decoded = try JSONDecoder().decode(RuleFingering.Configuration.self,from:Data("{}".utf8))
        for configuration in [RuleFingering.Configuration(), decoded] {
            var e = RuleFingering(configuration:configuration)
            for index in 0..<10 {
                _ = e.begin(slot:0,at:.init(-97.5+54*Double(index),162.5),time:Double(index)*0.2,tonic:60,mode:.major)
                e.end(slot:0,time:Double(index)*0.2+0.05)
            }
            XCTAssertEqual(Set(e.memories(at:2).map(\.note)),Set(60...69))
        }
    }

    func testBottomExclusionAllowsSoundButNeverSavesReleaseTargetsOrErasesEarlierSafeNote() {
        let safe = SurfacePoint(-97.5,162.5), unsafe = SurfacePoint(-97.5,190)
        for pitchChanging in [false,true] {
            var e = RuleFingering(); e.memoryMaxY = 170
            _ = e.begin(slot:0,at:safe,time:0,tonic:60,mode:.major)
            e.end(slot:0,time:0.05)
            _ = e.begin(slot:0,at:pitchChanging ? .init(safe.x,98.5) : safe,time:0.2,tonic:60,mode:.major)
            _ = e.move(slot:0,at:unsafe,time:0.3,tonic:60,mode:.major)
            XCTAssertEqual(e.active[0]?.note,60,"Bottom region must remain playable")
            e.end(slot:0,at:unsafe,time:0.4)
            XCTAssertEqual(e.memories(at:0.5).map(\.point),[safe],"An excluded gesture must not replace a separate safe attack")
            XCTAssertEqual(e.memories(at:0.5).first?.time,0.05,"Excluded release must not refresh an old target")
        }
        var e = RuleFingering(); e.memoryMaxY = 170
        _ = e.begin(slot:0,at:unsafe,time:0,tonic:60,mode:.major)
        XCTAssertFalse(e.active.isEmpty)
        XCTAssertTrue(e.memories(at:0).isEmpty)
        e.end(slot:0,time:0.1)
        XCTAssertTrue(e.memories(at:0.2).isEmpty)
        _ = e.begin(slot:0,at:safe,time:1,tonic:60,mode:.major)
        e.end(slot:0,at:unsafe,time:1.1)
        XCTAssertTrue(e.memories(at:1.2).isEmpty,"Release can cross the boundary without any move event")
    }

    func testBoundaryChangePermanentlyPrunesHiddenTargetsAndResetPreservesGeometry() {
        var e = RuleFingering()
        _ = e.begin(slot:0,at:.init(-97.5,162.5),time:0,tonic:60,mode:.major)
        e.end(slot:0,time:0.05)
        _ = e.begin(slot:0,at:.init(-43.5,162.5),time:0.2,tonic:60,mode:.major)
        e.end(slot:0,time:0.25)
        e.memoryMaxY = 150
        XCTAssertTrue(e.memories(at:0.3).isEmpty)
        e.memoryMaxY = nil
        XCTAssertTrue(e.memories(at:0.4).isEmpty,"Restoring geometry must not resurrect invisible pitch targets")
        XCTAssertEqual(e.begin(slot:0,at:.init(-43.5,162.5),time:3,tonic:60,mode:.major)?.rule,.phraseStart)
        e.memoryMaxY = 150
        e.reset()
        XCTAssertEqual(e.memoryMaxY,150)
        _ = e.begin(slot:0,at:.init(-43.5,162.5),time:0,tonic:60,mode:.major)
        e.end(slot:0,time:0.1)
        XCTAssertTrue(e.memories(at:0.2).isEmpty)
    }

}

extension NoteMemoryTests {
    func testEchoKeepsContactIdentityFromAttackThroughReleaseAndRepeat() {
        let target = SurfacePoint(0, 0)
        var fingering = RuleFingering()
        var motion = PerformanceMotion(sampleRate: 1_000)
        let point = SurfacePoint(0.5, 0.5)
        let decision = fingering.begin(slot: 0, at: target, time: 1, tonic: 60, mode: .major)
        XCTAssertNotNil(decision)
        guard let note = decision?.note else { return }
        motion.ingest(.init(frame: 1_000, id: 0, kind: .attack, note: note, point: point))
        XCTAssertEqual(fingering.memories(at: 1).first?.contactID, 0)
        XCTAssertEqual(fingering.memories(at: 1).first?.opacity, 1)
        XCTAssertEqual(motion.marks(at: 1_000).first?.held, true)

        // A short tap still hands the same ring to the remembered note.
        fingering.end(slot: 0, at: target, time: 1.001)
        motion.ingest(.init(frame: 1_001, id: 0, kind: .release, note: note, point: point))
        for frame in [1_001, 1_400, 1_640, 1_641] {
            let memory = fingering.memories(at: Double(frame) / 1_000).first
            XCTAssertEqual(memory?.contactID, 0)
            XCTAssertEqual(memory?.point, target)
            XCTAssertGreaterThan(memory?.opacity ?? 0, 0.9)
            let marks = motion.marks(at: Int64(frame))
            XCTAssertEqual(marks.isEmpty, frame >= 1_641)
        }

        let repeatNote = fingering.begin(slot: 1, at: .init(5, 2), time: 1.7, tonic: 60, mode: .major)
        XCTAssertEqual(repeatNote?.note, note)
        XCTAssertEqual(fingering.memories(at: 1.7).first?.point, target)
        XCTAssertEqual(fingering.memories(at: 1.7).first?.contactID, 1)
    }

    func testSlidePassesOnlyItsFinalEndpointToTheSameContactMemory() {
        var fingering = RuleFingering()
        XCTAssertNotNil(fingering.begin(slot: 2, at: .init(0, 0), time: 1, tonic: 60, mode: .major))
        let changed = fingering.move(slot: 2, at: .init(0, -64), time: 1.1, tonic: 60, mode: .major)
        XCTAssertNotNil(changed)
        let endpoint = SurfacePoint(3, -70)
        _ = fingering.move(slot: 2, at: endpoint, time: 1.2, tonic: 60, mode: .major)
        let during = fingering.memories(at: 1.2)
        fingering.end(slot: 2, at: endpoint, time: 1.201)
        let after = fingering.memories(at: 1.201)
        XCTAssertEqual(during.count, 1)
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(during.first?.point, endpoint)
        XCTAssertEqual(after.first?.point, endpoint)
        XCTAssertEqual(after.first?.contactID, during.first?.contactID)
        XCTAssertEqual(after.first?.note, changed?.note)
    }
}
