import XCTest
@testable import MusicCore

final class AdvancedSettingsTests: XCTestCase {
    func testExistingPatchMigratesOnceAndExternalChangesSurviveRestart() throws {
        let suite = "Vibophone.AdvancedSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        var saved = SynthPatch(); saved.cutoff = 0.83; saved.echo = 0.42
        let initial = AdvancedSettings.read(saved,prefix:"sound",defaults:defaults)
        XCTAssertEqual(initial,saved)
        XCTAssertEqual(defaults.double(forKey:"sound.cutoff"),0.83)
        // Settings.app edits individual keys; old packed preferences must not overwrite them.
        defaults.set(0.21,forKey:"sound.cutoff")
        let restarted = AdvancedSettings.read(saved,prefix:"sound",defaults:defaults)
        XCTAssertEqual(restarted.cutoff,0.21)
        XCTAssertEqual(restarted.echo,0.42)
        // A corrupt individual preference must not discard other valid changes.
        defaults.set("invalid",forKey:"sound.echo")
        XCTAssertEqual(AdvancedSettings.read(saved,prefix:"sound",defaults:defaults).cutoff,0.21)
        XCTAssertEqual(AdvancedSettings.read(saved,prefix:"sound",defaults:defaults).echo,0.42)
        var edited = restarted; edited.cutoff = 0.67
        AdvancedSettings.write(edited,prefix:"sound",defaults:defaults)
        XCTAssertEqual(AdvancedSettings.read(saved,prefix:"sound",defaults:defaults).cutoff,0.67,
                       "Edits in the restored synth must survive the next Settings.app import")

    }
}

final class SoundMemoriesTests: XCTestCase {
    func testSparseMemoriesCycleAfterRestartAndSkipClearedSlots() throws {
        let suite = "Vibophone.Memories.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var bank = SoundMemories<SynthPatch>("lead", defaults: defaults)
        let original = SynthPatch()
        var edited = original
        edited.cutoff = 0.1
        XCTAssertNil(bank.next(for: original, forward: true))
        bank.save(original, to: 1)
        bank.save(edited, to: 4)
        edited.echo = 1
        XCTAssertNil(bank.active(for: edited))
        defaults.set(Data([0]), forKey: "lead.2")
        var reloaded = SoundMemories<SynthPatch>("lead", defaults: defaults)
        XCTAssertEqual(reloaded.occupied, [1, 4])
        XCTAssertEqual(reloaded.next(for: edited, forward: true), 1)
        XCTAssertEqual(reloaded.next(for: edited, forward: false), 4)
        let recalled = try XCTUnwrap(reloaded.recall(4))
        XCTAssertEqual(recalled.cutoff, 0.1)
        XCTAssertEqual(recalled.echo, original.echo)
        XCTAssertEqual(reloaded.next(for: recalled, forward: true), 1)
        XCTAssertEqual(reloaded.next(for: original, forward: false), 4)
        reloaded.save(original, to: 4)
        XCTAssertEqual(SoundMemories<SynthPatch>("lead", defaults: defaults).active(for: original), 4)
        reloaded.remove(4)
        XCTAssertEqual(SoundMemories<SynthPatch>("lead", defaults: defaults).occupied, [1])
    }

    func testHarmonyRecallsMotionAndBothVoicesIndependentlyOfMelody() throws {
        let suite = "Vibophone.Memories.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var lead = SoundMemories<SynthPatch>("lead", defaults: defaults)
        var harmony = SoundMemories<HarmonyPreset>("harmony", defaults: defaults)
        var motion = HarmonyMotion()
        motion.pattern = .outsideIn
        motion.octaves = 3
        let sound = HarmonyPreset(pad: .harmonyPad, arp: .harmonyArpeggio, motion: motion, arpeggio: true)
        lead.save(.study, to: 1)
        harmony.save(sound, to: 1)
        var reloaded = SoundMemories<HarmonyPreset>("harmony", defaults: defaults)
        XCTAssertEqual(reloaded.recall(1), sound)
        XCTAssertEqual(lead.recall(1), .study)
    }

    func testSharedSlotsMigrateOnceWithoutLinkingRegisters() throws {
        let suite = "RegisterSounds.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var old = SoundMemories<SynthPatch>("v4.presets.lead", defaults: defaults)
        old.save(.study, to: 2)
        let bank = RegisterSounds(defaults: defaults)
        XCTAssertEqual(bank.last, 1)
        bank.seed(.study)
        var bass = bank.slots(0)
        XCTAssertEqual(bass.recall(2), .study)
        bass.remove(2)
        bank.store(.harmonyPad, at: 0)
        XCTAssertEqual(bank.activate(2), .study)
        let restored = RegisterSounds(defaults: defaults)
        restored.seed(SynthPatch())
        XCTAssertEqual(restored.last, 2)
        XCTAssertEqual(restored.activate(0), .harmonyPad)
        XCTAssertTrue(restored.slots(0).occupied.isEmpty)
        XCTAssertEqual(restored.slots(1).occupied, [2])
        XCTAssertEqual(restored.slots(2).occupied, [2])
    }
}
