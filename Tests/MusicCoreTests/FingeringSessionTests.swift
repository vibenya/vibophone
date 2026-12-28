import XCTest
@testable import MusicCore

final class FingeringSessionTests: XCTestCase {
    private func phrase() -> FingeringSession {
        var session = FingeringSession()
        for (p,t) in [(SurfacePoint(-97.5,162.5),0.0),(.init(-97.5,98.5),0.2),(.init(-43.5,98.5),0.4)] {
            session.append(.init(action:.begin,point:p,time:t))
            session.append(.init(action:.end,time:t+0.05))
        }
        var closer = RuleFingering.Configuration(); closer.degreeDistance = 32
        session.append(.init(action:.configure,time:0.5,configuration:closer))
        session.append(.init(action:.begin,point:.init(-43.5,34.5),time:0.6))
        session.append(.init(action:.end,time:0.65))
        session.append(.init(action:.reset,time:0.7))
        session.append(.init(action:.begin,point:.init(-97.5,98.5),time:0.8))
        return session
    }

    func testSerializedSessionReplaysInputsAndIgnoresTamperedObservations() throws {
        var data = try JSONSerialization.jsonObject(with:JSONEncoder().encode(phrase())) as! [String:Any]
        var events = data["events"] as! [[String:Any]]
        // Deliberately false observation must never train or seed the replay.
        events[0]["decision"] = ["id":999,"point":["x":0,"y":0],"note":99,"time":0,
                                  "rule":"initial","explanation":"tampered","candidates":[]]
        data["events"] = events
        let restored = try JSONDecoder().decode(FingeringSession.self,from:JSONSerialization.data(withJSONObject:data))
        let replay = try restored.replay()
        XCTAssertEqual(replay.compactMap { $0?.note },[60,62,63,65,60])
        XCTAssertEqual(replay.count,11,"Every input retains its index, including releases and configuration")
        XCTAssertEqual(replay.compactMap { $0?.id },[1,2,3,4,1],"Reset starts a new causal phrase")
        XCTAssertEqual(replay[7]?.rule,.scaleStep)
        XCTAssertEqual(replay[10]?.rule,.initial)
        XCTAssertEqual(restored.events[0].decision?.note,99,"Observations remain available for comparison")
    }

    func testOverrideAppliesAcrossRecordedConfigurationChangesAndResets() throws {
        let notes = try phrase().replay(configuration:.init()).compactMap { $0?.note }
        XCTAssertEqual(notes,[60,62,63,64,60])
    }

    func testBoundedRecordingKeepsItsInitialContextAndDeclaresMissingTail() throws {
        var session = FingeringSession()
        session.append(.init(action:.begin,time:0))
        for index in 1..<20_000 { session.append(.init(action:.move,time:Double(index))) }
        session.append(.init(action:.move,point:.init(0,-64),time:20_000))
        let restored = try JSONDecoder().decode(FingeringSession.self,from:JSONEncoder().encode(session))
        XCTAssertTrue(restored.truncated)
        XCTAssertEqual(restored.events.first?.action,.begin)
        XCTAssertEqual(restored.events.last?.time,19_999)
        let replay = try restored.replay()
        XCTAssertEqual(replay.count,20_000)
        XCTAssertEqual(replay.compactMap { $0?.note },[64],"The omitted movement cannot enter the replay")
    }

    func testUnsupportedOrOversizedImportedSessionsCannotSilentlyReplay() throws {
        let data = try JSONEncoder().encode(phrase())
        var object = try JSONSerialization.jsonObject(with:data) as! [String:Any]
        object["version"] = 99
        let future = try JSONDecoder().decode(FingeringSession.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertThrowsError(try future.replay()) { error in
            guard case FingeringSession.ReplayError.unsupportedVersion = error else { return XCTFail("Unexpected error: \(error)") }
        }
        object["version"] = 5
        let first = (object["events"] as! [[String:Any]])[0]
        object["events"] = Array(repeating:first,count:20_001)
        let oversized = try JSONDecoder().decode(FingeringSession.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertThrowsError(try oversized.replay()) { error in
            guard case FingeringSession.ReplayError.tooManyEvents = error else { return XCTFail("Unexpected error: \(error)") }
        }
    }
    func testReplayUsesRecordedSurfaceSizeForLearnedFirstNote() throws {
        var session = FingeringSession()
        session.append(.init(action:.begin,point:.init(-50,50),time:0,surface:.init(width:200,height:200)))
        let restored = try JSONDecoder().decode(FingeringSession.self,from:JSONEncoder().encode(session))
        XCTAssertEqual(try restored.replay().first??.note,60)
        var old = try JSONSerialization.jsonObject(with:JSONEncoder().encode(session)) as! [String:Any]
        old["version"] = 1
        let legacy = try JSONDecoder().decode(FingeringSession.self,from:JSONSerialization.data(withJSONObject:old))
        XCTAssertThrowsError(try legacy.replay(),"Build 53 journals must not silently run a different interpreter")
    }

    func testReleaseEndpointSurvivesSerializationWhileOmittedEndpointsKeepLastSlidePosition() throws {
        let start = SurfacePoint(-97.5,162.5), lastMove = SurfacePoint(-97.5,98.5)
        for release in [SurfacePoint(97.5,0), nil] {
            var session = FingeringSession()
            session.append(.init(action:.begin,point:start,time:0))
            session.append(.init(action:.move,point:lastMove,time:0.2))
            session.append(.init(action:.end,time:0.3,releasePoint:release))
            session.append(.init(action:.begin,point:release ?? lastMove,time:3))
            let restored = try JSONDecoder().decode(FingeringSession.self,from:JSONEncoder().encode(session))
            XCTAssertEqual(try restored.replay().compactMap { $0?.note },[60,62,62])
        }
    }

    func testReplayCarriesMemoryExclusionThroughSerializedTouchEvents() throws {
        var session = FingeringSession()
        let start = SurfacePoint(-97.5,162.5), chromatic = SurfacePoint(-43.5,162.5)
        session.append(.init(action:.begin,point:start,time:0,memoryMaxY:170))
        session.append(.init(action:.end,time:0.05,memoryMaxY:170))
        session.append(.init(action:.begin,point:chromatic,time:0.2,memoryMaxY:170))
        session.append(.init(action:.end,time:0.25,memoryMaxY:150))
        session.append(.init(action:.begin,point:chromatic,time:3,memoryMaxY:150))
        let restored = try JSONDecoder().decode(FingeringSession.self,from:JSONEncoder().encode(session))
        let replay = try restored.replay().compactMap { $0 }
        XCTAssertEqual(replay.map(\.note),[60,61,60],"Excluded C# must not survive as an invisible repeat target")
        XCTAssertEqual(replay.last?.rule,.phraseStart)
    }

}
