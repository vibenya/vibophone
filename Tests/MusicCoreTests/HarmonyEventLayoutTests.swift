import XCTest
@testable import MusicCore

final class HarmonyEventLayoutTests: XCTestCase {
    private func events(_ times:[Double]) -> [HarmonyEvent] {
        times.enumerated().map { .init(time:$0.element,chord:.init(root:[60,65,67][$0.offset%3],minor:false)) }
    }
    func testQuickChangesKeepExactTicksAndSeparateBadges() {
        let times = [0.0,0.05,0.10,0.15,0.20]
        let markers = HarmonyEventLayout.markers(events:events(times),duration:8)
        XCTAssertEqual(markers.count,5)
        for marker in markers { XCTAssertEqual(marker.anchorPhase,times[marker.eventIndex]/8,accuracy:1e-12) }
        assertSeparated(markers)
        XCTAssertTrue(markers.contains { abs($0.badgePhase-$0.anchorPhase) > 0.01 })
    }
    func testWrapClusterAndThreeNearbyChangesStayDistinct() {
        let markers = HarmonyEventLayout.markers(events:events([0,0.5,0.55,0.6,3.99]),duration:4)
        assertSeparated(markers)
        XCTAssertEqual(markers.last!.anchorPhase,3.99/4,accuracy:1e-12)
    }
    func testUncrowdedEventsRemainOnTheirTimeAngles() {
        let markers = HarmonyEventLayout.markers(events:events([0,1,2]),duration:3)
        for marker in markers { XCTAssertEqual(marker.anchorPhase,marker.badgePhase,accuracy:1e-12) }
    }
    func testOneEventAndEmptyLoop() {
        XCTAssertEqual(HarmonyEventLayout.markers(events:[],duration:0),[])
        let marker = HarmonyEventLayout.markers(events:events([0]),duration:2).first!
        XCTAssertEqual(marker.anchorPhase,0); XCTAssertEqual(marker.badgePhase,0)
    }
    private func assertSeparated(_ markers:[HarmonyEventMarker],file:StaticString = #filePath,line:UInt = #line) {
        let phases = markers.map(\.badgePhase).sorted()
        for i in phases.indices {
            let next = i+1 < phases.count ? phases[i+1] : phases[0]+1
            XCTAssertGreaterThanOrEqual(next-phases[i],0.10-1e-10,file:file,line:line)
        }
    }
}
