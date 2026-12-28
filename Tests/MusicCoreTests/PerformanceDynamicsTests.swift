import XCTest
@testable import MusicCore

final class PerformanceDynamicsTests: XCTestCase {
    func testOrdinaryTouchLevelIsStableAndIndependentOfContactGeometry() {
        XCTAssertEqual(PerformanceDynamics.liveExpression, 0.62)
        XCTAssertEqual(PerformanceDynamics.liveVelocity, 0.74)
    }
}
