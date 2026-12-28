import XCTest
@testable import MusicCore

final class HarmonyInstrumentTests: XCTestCase {
    func testCircleRestoresExactlySixFamiliarTriads() {
        let circle = HarmonyCircle(tonic:60,mode:.major)
        XCTAssertEqual(circle.chords.map(\.label), ["F","C","G","Dm","Am","Em"])
        XCTAssertEqual(circle.chords.count,6)
        XCTAssertEqual(Set(circle.chords.map(\.label)).count,6)
        for mode in MusicalMode.allCases {
            let chords = HarmonyCircle(tonic:57,mode:mode).chords
            XCTAssertEqual(chords.count,6)
            XCTAssertEqual(Set(chords.map(\.label)).count,6)
            XCTAssertTrue(chords.allSatisfy { $0.note(at:2)-$0.root == 7 })
        }
    }
    func testMelodyMappingPreservesChordTonesAndRegister() {
        let chord = HarmonyChord(root:60,minor:true)
        XCTAssertEqual(chord.map(midi:75),75)
        XCTAssertEqual(chord.map(midi:76),75)
        for midi in 24...100 {
            XCTAssertTrue([0,3,7].contains((chord.map(midi:midi)-60+120)%12))
            XCTAssertLessThanOrEqual(abs(chord.map(midi:midi)-midi),2)
        }
    }
    func testUntriggeredArmPreservesLoopAndHumanTiming() {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:.init(root:60,minor:false))
        loop.arm(atTime:0)
        loop.select(.init(root:65,minor:false),atTime:2)
        loop.select(.init(root:67,minor:false),atTime:2.1)
        loop.release(atTime:2.25)
        XCTAssertEqual(loop.duration,0.25,accuracy:0.000001)
        loop.prepareBuffer()
        XCTAssertEqual(loop.sample().root,65)
        for _ in 1..<800 { _ = loop.sample() }
        XCTAssertEqual(loop.sample().root,67)
        for _ in 801..<2000 { _ = loop.sample() }
        XCTAssertEqual(loop.sample().root,65)
        let saved = loop.snapshot()
        loop.arm(atTime:10); loop.release(atTime:55)
        XCTAssertEqual(loop.snapshot(),saved)
    }
    func testExtremeRegisterMapsToChordAndTransposeKeepsLoopPhase() {
        let chord = HarmonyChord(root:64,minor:false)
        XCTAssertEqual(chord.map(midi:24),28)
        let loop = HarmonyLoop(sampleRate:8000,initialChord:.init(root:60,minor:false))
        loop.arm(atTime:0); loop.select(.init(root:60,minor:false),atTime:1)
        loop.select(.init(root:67,minor:false),atTime:1.1); loop.release(atTime:1.2)
        loop.prepareBuffer()
        for _ in 0..<400 { _ = loop.sample() }
        let position = loop.position
        loop.transpose(semitones:2); loop.prepareBuffer()
        XCTAssertEqual(loop.position,position)
        XCTAssertEqual(loop.sample().root,62)
        XCTAssertEqual(loop.snapshot().events.map(\.chord.root),[62,69])
        XCTAssertEqual(loop.duration,0.2,accuracy:0.000001)
        loop.setPlaying(false); loop.prepareBuffer(); loop.transpose(semitones:1); loop.prepareBuffer()
        XCTAssertEqual(loop.sample().root,63)
    }
    func testPauseAndRestoreNeverStartPlayback() throws {
        let loop = HarmonyLoop(sampleRate:8000,initialChord:.init(root:60,minor:false))
        loop.arm(atTime:0); loop.select(.init(root:62,minor:true),atTime:0.1); loop.release(atTime:0.3)
        let data = try JSONEncoder().encode(loop.snapshot())
        let copy = HarmonyLoop(sampleRate:48000,initialChord:.init(root:60,minor:false))
        XCTAssertTrue(copy.restore(try JSONDecoder().decode(HarmonyLoopSnapshot.self,from:data)))
        XCTAssertFalse(copy.playing)
        copy.setPlaying(true); copy.prepareBuffer()
        for _ in 0..<2400 { _ = copy.sample() }
        copy.setPlaying(false); copy.prepareBuffer()
        let position = copy.position
        for _ in 0..<100 { _ = copy.sample() }
        XCTAssertEqual(copy.position,position)
    }
    func testPadAndArpProduceFiniteDistinctStereoAndRelease() {
        for style in HarmonySound.allCases {
            let synth = HarmonySynth(sampleRate:8000)
            synth.setChord(.init(root:60,minor:false),audible:true,style:style)
            var energy = 0.0, stereo = 0.0
            for _ in 0..<8000 {
                let left = synth.sample()
                XCTAssertTrue(left.isFinite && synth.rightSample.isFinite)
                energy += Double(left*left)
                stereo += Double(abs(left-synth.rightSample))
            }
            XCTAssertGreaterThan(energy,0.01); XCTAssertGreaterThan(stereo,0.01)
            synth.setChord(.init(root:60,minor:false),audible:false,style:style)
            for _ in 0..<40000 { _ = synth.sample() }
            XCTAssertLessThan(abs(synth.sample()),0.0001)
        }
    }
}
