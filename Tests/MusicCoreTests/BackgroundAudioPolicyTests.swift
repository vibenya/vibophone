import XCTest
@testable import MusicCore

final class BackgroundAudioPolicyTests: XCTestCase {
    func testOnlyAudibleFinishedLoopsKeepBackgroundAudioAlive() {
        XCTAssertFalse(BackgroundAudioPolicy.shouldContinue(melodicRunning:false,audibleMelody:true,harmonyRunning:false,audibleHarmony:true))
        XCTAssertFalse(BackgroundAudioPolicy.shouldContinue(melodicRunning:true,audibleMelody:false,harmonyRunning:true,audibleHarmony:false))
        XCTAssertTrue(BackgroundAudioPolicy.shouldContinue(melodicRunning:true,audibleMelody:true,harmonyRunning:false,audibleHarmony:false))
        XCTAssertTrue(BackgroundAudioPolicy.shouldContinue(melodicRunning:false,audibleMelody:false,harmonyRunning:true,audibleHarmony:true))
    }
    func testInterruptionResumesOnlyPriorPartsAndOnlyWithSystemPermission() {
        var policy = BackgroundAudioPolicy()
        policy.beginInterruption(playing:[.melody])
        policy.beginInterruption(playing:[])
        XCTAssertEqual(policy.endInterruption(shouldResume:true),[.melody])
        XCTAssertFalse(policy.interrupted)
        policy.beginInterruption(playing:[.melody,.harmony])
        XCTAssertTrue(policy.endInterruption(shouldResume:false).isEmpty)
        XCTAssertTrue(policy.endInterruption(shouldResume:true).isEmpty)
    }
    func testExplicitPauseOrDisconnectedHeadphonesCancelsAutomaticResume() {
        var policy = BackgroundAudioPolicy()
        policy.beginInterruption(playing:[.melody,.harmony])
        policy.cancelResume()
        XCTAssertTrue(policy.endInterruption(shouldResume:true).isEmpty)
    }
}
