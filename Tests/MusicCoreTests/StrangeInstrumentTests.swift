import XCTest
@testable import MusicCore

final class StrangeInstrumentTests: XCTestCase {
    func testEmptyLoopIsSilentAndLiveAudioIsNotMuted() {
        let loop = LiveLooper(sampleRate: 100, maximumSeconds: 10)
        loop.start(); loop.prepareBuffer()
        for _ in 0..<500 { XCTAssertEqual(loop.process(left: 0, right: 0).0, 0) }
        XCTAssertEqual(loop.process(left: 0.3, right: 0.4).0, 0.3)
    }
}
