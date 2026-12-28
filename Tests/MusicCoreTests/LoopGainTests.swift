import XCTest
@testable import MusicCore

final class LoopGainTests: XCTestCase {
    func testGainChangesPersistAndInvalidGainCannotPoisonAudio() throws {
        let loop = LiveLooper(sampleRate:1000,maximumSeconds:1)
        let revision = loop.revision
        loop.setGain(track:2,gain:0.3)
        XCTAssertGreaterThan(loop.revision,revision)
        loop.setGain(track:2,gain:.nan)
        XCTAssertEqual(loop.gain(track:2),0.3)
        let data = try JSONEncoder().encode(loop.snapshot())
        let restored = LiveLooper(sampleRate:1000,maximumSeconds:1)
        XCTAssertTrue(restored.restore(try JSONDecoder().decode(LoopSnapshot.self,from:data)))
        XCTAssertEqual(restored.gain(track:2),0.3)
        var old = try JSONSerialization.jsonObject(with:data) as! [String:Any]
        old.removeValue(forKey:"gains"); old["version"] = 4
        let legacy = try JSONDecoder().decode(LoopSnapshot.self,from:JSONSerialization.data(withJSONObject:old))
        XCTAssertTrue(restored.restore(legacy)); XCTAssertEqual(restored.gain(track:2),1)
    }
    func testVolumeChangesOnlyChosenPlaybackAndLeavesCapturePCMIntact() {
        let loop = LiveLooper(sampleRate:1000,maximumSeconds:1)
        loop.beginCapture(track:0); loop.prepareBuffer()
        for _ in 0..<400 { _ = loop.process(left:0.4,right:0.2) }
        loop.endCapture(track:0,commit:true); loop.prepareBuffer()
        loop.suspend()
        let original = loop.snapshot().layers
        loop.setGain(track:0,gain:0.25)
        loop.start(); loop.prepareBuffer()
        for _ in 0..<100 { _ = loop.process(left:0,right:0) }
        let sample = loop.process(left:0.1,right:0.1)
        XCTAssertEqual(sample.0,0.2,accuracy:0.001)
        XCTAssertEqual(sample.1,0.15,accuracy:0.001)
        loop.suspend(); XCTAssertEqual(loop.snapshot().layers,original)
    }
}
