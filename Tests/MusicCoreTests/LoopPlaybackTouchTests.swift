import XCTest
@testable import MusicCore

final class LoopPlaybackTouchTests:XCTestCase {
    func testCaptureKeepsCoordinatesAndLegacyFramesDecodeWithoutThem() throws {
        let c = AudioControls(); c.setPlaying(true)
        c.noteOn(60,newContact:true,point:.init(0.2,0.7))
        let r = SynthRenderer(sampleRate:8000,controls:c); r.prepareBuffer()
        XCTAssertEqual(r.melodicFrame.touch0!.x,0.2,accuracy:0.0001)
        XCTAssertEqual(r.melodicFrame.touch0!.y,0.7,accuracy:0.0001)
        var dictionary = try JSONSerialization.jsonObject(with:JSONEncoder().encode(r.melodicFrame)) as! [String:Any]
        dictionary.removeValue(forKey:"touch0")
        let old = try JSONDecoder().decode(MelodicFrame.self,from:JSONSerialization.data(withJSONObject:dictionary))
        XCTAssertNil(old.touch0)
    }
    func testEveryUnmutedLoopPublishesItsOwnTouchAndRepeatsAttack() {
        let loop = LiveLooper(sampleRate:8000,maximumSeconds:1)
        var f = MelodicFrame(); f.first = 128 | 60 | (1<<16); f.touch0 = .init(0.2,0.7)
        var g = f; g.touch0 = .init(0.8,0.3)
        let pcm = Data(count:800*8)
        XCTAssertTrue(loop.restore(.init(sampleRate:8000,muted:0,layers:[pcm,pcm,Data(),Data()],positions:[0,0,0,0],melodies:[.init(duration:0.1,events:[.init(time:0,state:f)]),.init(duration:0.1,events:[.init(time:0,state:g)]),nil,nil])))
        loop.start();loop.prepareBuffer();_ = loop.process(left:0,right:0)
        let first = loop.playbackTouch(track:0,voice:0)!
        XCTAssertEqual(first.point.x,0.2,accuracy:0.0001)
        XCTAssertEqual(loop.playbackTouch(track:1,voice:0)!.point.x,0.8,accuracy:0.0001)
        for _ in 1...800 { _ = loop.process(left:0,right:0) }
        XCTAssertNotEqual(loop.playbackTouch(track:0,voice:0)!.revision,first.revision)
        loop.setMuted(track:1,muted:true);loop.prepareBuffer();_ = loop.process(left:0,right:0)
        XCTAssertNil(loop.playbackTouch(track:1,voice:0))
        loop.stop();loop.prepareBuffer()
        XCTAssertNil(loop.playbackTouch(track:0,voice:0))
    }
}
