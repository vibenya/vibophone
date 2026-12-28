import XCTest
@testable import MusicCore

final class AutomaticMixProcessorTests: XCTestCase {
    func testQuietIndependentPartsKeepTheirOriginalBalance() {
        let mix = AutomaticMixProcessor(sampleRate: 48000)
        for frame in 0..<48000 {
            let melody = Float(sin(Double(frame) * 2 * .pi * 82 / 48000) * 0.01)
            let harmony = Float(sin(Double(frame) * 2 * .pi * 110 / 48000) * 0.04)
            let output = mix.process(melodyLeft: melody, melodyRight: melody * 0.5,
                                     harmonyLeft: harmony, harmonyRight: harmony * 0.5)
            XCTAssertEqual(output.0, melody + harmony, accuracy: 0.000001)
            XCTAssertEqual(output.1, output.0 * 0.5, accuracy: 0.000001)
        }
    }

    func testLowMelodyMakesGentleRoomInHarmonyWhileHighMelodyDoesNot() {
        func harmonyLevel(melodyFrequency: Double, harmonyFrequency: Double) -> Double {
            let mix = AutomaticMixProcessor(sampleRate: 48000)
            var energy = 0.0
            for frame in 0..<96000 {
                let melody = Float(sin(Double(frame) * 2 * .pi * melodyFrequency / 48000) * 0.16)
                let harmony = Float(sin(Double(frame) * 2 * .pi * harmonyFrequency / 48000) * 0.08)
                let output = mix.process(melodyLeft: melody, melodyRight: melody * 0.5,
                                         harmonyLeft: harmony, harmonyRight: harmony * 0.5)
                XCTAssertEqual(output.1, output.0 * 0.5, accuracy: 0.000001)
                if frame >= 48000 { energy += pow(Double(output.0 - melody), 2) }
            }
            return sqrt(energy / 48000)
        }
        let dryLevel = 0.08 / sqrt(2.0)
        let low = harmonyLevel(melodyFrequency: 82, harmonyFrequency: 110)
        XCTAssertLessThan(low, dryLevel * 0.88)
        XCTAssertGreaterThan(low, dryLevel * 0.65, "Space, not an audible disappearance of accompaniment")
        XCTAssertEqual(harmonyLevel(melodyFrequency: 1000, harmonyFrequency: 110), dryLevel, accuracy: 0.001)
        XCTAssertGreaterThan(harmonyLevel(melodyFrequency: 82, harmonyFrequency: 2000), dryLevel * 0.98)
    }

    func testHarmonyRegainsBodyAfterLowMelodyReleases() {
        let mix = AutomaticMixProcessor(sampleRate: 48000)
        var recoveredEnergy = 0.0
        for frame in 0..<192000 {
            let melody = frame < 48000 ? Float(sin(Double(frame) * 2 * .pi * 82 / 48000) * 0.16) : 0
            let harmony = Float(sin(Double(frame) * 2 * .pi * 110 / 48000) * 0.08)
            let output = mix.process(melodyLeft: melody, melodyRight: melody,
                                     harmonyLeft: harmony, harmonyRight: harmony)
            XCTAssertTrue(output.0.isFinite)
            if frame >= 144000 { recoveredEnergy += Double(output.0 * output.0) }
        }
        XCTAssertEqual(sqrt(recoveredEnergy / 48000), 0.08 / sqrt(2.0), accuracy: 0.001)
    }

    func testQuietSignalIsUnchanged() {
        let mix = AutomaticMixProcessor(sampleRate: 48000)
        for frame in 0..<48000 {
            let input = Float(sin(Double(frame) * 2 * .pi * 330 / 48000) * 0.05)
            let output = mix.process(left: input, right: input * 0.4)
            XCTAssertEqual(output.0, input)
            XCTAssertEqual(output.1, input * 0.4)
        }
    }

    func testDenseLowMidIsReducedWithoutFlatteningHighNotes() {
        func level(frequency: Double) -> Double {
            let mix = AutomaticMixProcessor(sampleRate: 48000)
            var energy = 0.0
            for frame in 0..<96000 {
                let input = Float(sin(Double(frame) * 2 * .pi * frequency / 48000) * 0.6)
                let output = mix.process(left: input, right: input)
                if frame >= 48000 { energy += Double(output.0 * output.0) }
            }
            return sqrt(energy / 48000)
        }
        let mid = level(frequency: 330), high = level(frequency: 5000)
        XCTAssertLessThan(mid, 0.35)
        XCTAssertGreaterThan(mid, 0.29) // No more than about 3 dB of band reduction.
        XCTAssertGreaterThan(high, 0.41)
    }

    func testOverloadIsBoundedAndStereoImageIsPreserved() {
        for rate in [8000.0, 44100, 48000, 96000] {
            let mix = AutomaticMixProcessor(sampleRate: rate)
            for frame in 0..<Int(rate) {
                let input = Float(sin(Double(frame) * 2 * .pi * 1000 / rate) * 5)
                let output = mix.process(left: input, right: input * 0.5)
                XCTAssertLessThanOrEqual(abs(output.0), 0.921)
                XCTAssertEqual(output.1, output.0 * 0.5, accuracy: 0.000001)
            }
        }
    }

    func testNonfiniteInputDoesNotPoisonFollowingAudio() {
        let mix = AutomaticMixProcessor(sampleRate: 48000)
        let invalid = mix.process(left: .nan, right: .infinity)
        XCTAssertEqual(invalid.0, 0); XCTAssertEqual(invalid.1, 0)
        let next = mix.process(left: 0.01, right: -0.01)
        XCTAssertEqual(next.0, 0.01); XCTAssertEqual(next.1, -0.01)
    }
}
