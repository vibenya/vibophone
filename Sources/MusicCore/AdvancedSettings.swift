import Foundation

/// Bridges existing Codable configurations to the scalar preferences edited by Settings.app.
/// Seed absent keys from the installed configuration, never overwrite the user's edits.
public enum AdvancedSettings {
    public static func write<T: Encodable>(_ value: T, prefix: String, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(value),
              let fields = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else { return }
        for (field,value) in fields { defaults.set(value,forKey:prefix+"."+field) }
    }
    public static func read<T: Codable>(_ current: T, prefix: String, defaults: UserDefaults = .standard) -> T {
        guard let data = try? JSONEncoder().encode(current),
              var fields = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else { return current }
        for (field,fallback) in fields {
            let key = prefix+"."+field
            guard let value = defaults.object(forKey:key) else {
                defaults.set(fallback,forKey:key); continue
            }
            var candidate = fields; candidate[field] = value
            // Validate each field independently so one malformed preference cannot discard the rest.
            if let encoded = try? JSONSerialization.data(withJSONObject:candidate),
               (try? JSONDecoder().decode(T.self,from:encoded)) != nil { fields = candidate }
        }
        guard let encoded = try? JSONSerialization.data(withJSONObject:fields),
              let result = try? JSONDecoder().decode(T.self,from:encoded) else { return current }
        return result
    }
}

/// Harmony memories include the playing style and both voices. The live mix
/// and the loop transport stay under the player's control on recall.
struct HarmonyPreset: Codable, Equatable {
    let pad: SynthPatch
    let arp: SynthPatch
    let motion: HarmonyMotion
    let arpeggio: Bool
}

/// Numbered memories map to fixed buttons. Separate keys isolate malformed slots.
struct SoundMemories<Sound: Codable & Equatable> {
    static var slots: ClosedRange<Int> { 1...4 }
    private var sounds: [Int: Sound] = [:]
    private let defaults: UserDefaults
    private let prefix: String
    private var selected: Int

    init(_ prefix: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.prefix = prefix
        selected = defaults.integer(forKey: prefix + ".selected")
        for slot in Self.slots {
            if let data = defaults.data(forKey: prefix + ".\(slot)") {
                sounds[slot] = try? JSONDecoder().decode(Sound.self, from: data)
            }
        }
    }

    var occupied: [Int] { Self.slots.filter { sounds[$0] != nil } }

    func active(for sound: Sound) -> Int? {
        sounds[selected] == sound ? selected : occupied.first { sounds[$0] == sound }
    }

    func next(for sound: Sound, forward: Bool) -> Int? {
        let slots = occupied
        guard let current = active(for: sound) else { return forward ? slots.first : slots.last }
        if forward { return slots.first { $0 > current } ?? slots.first }
        return slots.last { $0 < current } ?? slots.last
    }

    mutating func save(_ sound: Sound, to slot: Int) {
        guard Self.slots.contains(slot), let data = try? JSONEncoder().encode(sound) else { return }
        defaults.set(data, forKey: prefix + ".\(slot)")
        sounds[slot] = sound
        _ = recall(slot)
    }

    mutating func recall(_ slot: Int) -> Sound? {
        guard let sound = sounds[slot] else { return nil }
        selected = slot
        defaults.set(slot, forKey: prefix + ".selected")
        return sound
    }

    mutating func remove(_ slot: Int) {
        guard sounds.removeValue(forKey: slot) != nil else { return }
        defaults.removeObject(forKey: prefix + ".\(slot)")
    }
}

/// Seed each register once from the pre-bank sound and four shared slots.
/// Deleting a slot later must not resurrect the legacy copy on relaunch.
struct RegisterSounds {
    private let defaults: UserDefaults
    private let prefix = "v4.presets.register."
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var last: Int {
        guard let value = defaults.object(forKey: prefix + "active") as? Int,
              (0...2).contains(value) else { return 1 }
        return value
    }

    func seed(_ sound: SynthPatch) {
        guard !defaults.bool(forKey: prefix + "seeded") else { return }
        for index in 0...2 {
            store(sound, at: index)
            for suffix in ["1", "2", "3", "4", "selected"] {
                if let value = defaults.object(forKey: "v4.presets.lead." + suffix) {
                    defaults.set(value, forKey: prefix + "\(index)." + suffix)
                }
            }
        }
        defaults.set(true, forKey: prefix + "seeded")
    }

    func store(_ patch: SynthPatch, at index: Int) {
        if let data = try? JSONEncoder().encode(patch.sanitized) {
            defaults.set(data, forKey: prefix + "\(index).patch")
        }
    }

    func activate(_ index: Int) -> SynthPatch {
        defaults.set(index, forKey: prefix + "active")
        guard let data = defaults.data(forKey: prefix + "\(index).patch"),
              let patch = try? JSONDecoder().decode(SynthPatch.self, from: data) else { return SynthPatch() }
        return patch.sanitized
    }

    func slots(_ index: Int) -> SoundMemories<SynthPatch> {
        SoundMemories(prefix + String(index), defaults: defaults)
    }
}
