import XCTest
@testable import MusicCore

final class FactorySoundsTests: XCTestCase {
    func testEveryRoleHasChoicesAcrossAllVibes() {
        let sounds = FactorySound.all
        XCTAssertEqual(sounds.count, 50)
        XCTAssertEqual(Set(sounds.map(\.name)).count, sounds.count)
        for role in SoundRole.allCases {
            for vibe in SoundVibe.allCases {
                let choices = sounds.filter { $0.role == role && $0.vibe == vibe }
                XCTAssertGreaterThanOrEqual(choices.count, 2, "\(role) / \(vibe)")
            }
        }
        let bass = sounds.filter { $0.role == .bass }
        XCTAssertTrue(bass.contains { $0.name == "Trip Hop Bass" && $0.vibe == .tripHop })
        XCTAssertTrue(bass.contains { $0.name == "Hard Bass" && $0.vibe == .analog })
    }

    func testPatchesRemainDistinctAfterRendererQuantizationAndPreferenceRoundTrip() throws {
        let suite = "Vibophone.FactorySounds.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let mailbox = SynthPatchMailbox()
        var delivered = [SynthPatch]()
        for sound in FactorySound.all {
            XCTAssertEqual(sound.patch, sound.patch.sanitized, sound.name)
            AdvancedSettings.write(sound.patch, prefix: "factory", defaults: defaults)
            let restored = AdvancedSettings.read(SynthPatch(), prefix: "factory", defaults: defaults)
            XCTAssertEqual(restored, sound.patch, sound.name)
            mailbox.store(restored)
            let patch = mailbox.load(fallback: .study)
            XCTAssertFalse(delivered.contains(patch), sound.name)
            delivered.append(patch)
        }
    }

    func testEachSoundRendersFiniteAudibleOutputInItsVoice() {
        let rate = 16_000.0
        for sound in FactorySound.all {
            let sample: () -> Float
            switch sound.role {
            case .pad, .arp:
                let synth = HarmonySynth(sampleRate: rate)
                let style: HarmonySound = sound.role == .pad ? .pad : .arpeggio
                synth.setPatch(sound.patch, style: style)
                synth.prepareBuffer()
                synth.setChord(HarmonyChord(root: 57, minor: false), audible: true, style: style)
                sample = { synth.sample() }
            case .bass, .tenor, .alto:
                let controls = AudioControls()
                let synth = SynthRenderer(sampleRate: rate, controls: controls)
                controls.setSynthPatch(sound.patch)
                controls.setPlaying(true)
                controls.noteOn(sound.role == .bass ? 45 : sound.role == .tenor ? 57 : 69)
                synth.prepareBuffer()
                sample = { synth.sample() }
            }
            var peak: Float = 0
            for _ in 0..<9600 {
                let value = sample()
                guard value.isFinite else { return XCTFail(sound.name) }
                peak = max(peak, abs(value))
            }
            XCTAssertGreaterThan(peak, 0.01, sound.name)
            XCTAssertLessThan(peak, 1, sound.name)
        }
    }
}
