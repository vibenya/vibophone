import Foundation
import Synchronization

/// Older saved patches predate the bar oscillator. Keep the encoded value
/// scalar so it also round-trips through Settings and loop archives.
@propertyWrapper private struct BarMix: Codable, Equatable, Sendable {
    var wrappedValue: Double
    init(wrappedValue: Double) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode(Double.self)
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

private extension KeyedDecodingContainer {
    func decode(_ type: BarMix.Type, forKey key: Key) throws -> BarMix {
        try decodeIfPresent(type, forKey: key) ?? BarMix(wrappedValue: 0)
    }
}

/// Normalized, persistent sound-design controls. These change timbre, never note selection.
public struct SynthPatch: Codable, Equatable, Sendable {
    @BarMix var mallet = 0.0
    public var waveform = 0.48       // triangle → saw → pulse
    public var detune = 0.12         // second oscillator, 0–18 cents
    public var sub = 0.0             // explicit octave-below sine, off by default
    public var cutoff = 0.70         // logarithmic 70–14000 Hz
    public var resonance = 0.24
    public var drive = 0.22
    public var attack = 0.03
    public var decay = 0.34
    public var sustain = 0.78
    public var release = 0.20
    public var filterEnvelope = 0.30
    public var modulationRate = 0.30 // logarithmic 0.08–12 Hz
    public var modulation = 0.0      // filter only: no hidden pitch vibrato
    public var echo = 0.18
    public init() {}
    /// Plain, percussive voice for the fingering study: sounds while held,
    /// stops on release, no echo, so every repeated note is heard as a new one.
    public static let study: SynthPatch = {
        var p = SynthPatch()
        p.waveform = 0.3; p.detune = 0; p.cutoff = 0.72; p.resonance = 0.08; p.drive = 0.1
        p.attack = 0.0; p.decay = 0.3; p.sustain = 0.6; p.release = 0.03
        p.filterEnvelope = 0.45; p.modulation = 0; p.echo = 0
        return p
    }()
    public var sanitized: SynthPatch {
        var p = self
        func clean(_ value: Double, _ fallback: Double) -> Double {
            value.isFinite ? min(1, max(0, value)) : fallback
        }
        let d = SynthPatch()
        p.waveform = clean(waveform, d.waveform); p.detune = clean(detune, d.detune)
        p.sub = clean(sub, d.sub); p.cutoff = clean(cutoff, d.cutoff)
        p.resonance = clean(resonance, d.resonance); p.drive = clean(drive, d.drive)
        p.attack = clean(attack, d.attack); p.decay = clean(decay, d.decay)
        p.sustain = clean(sustain, d.sustain); p.release = clean(release, d.release)
        p.filterEnvelope = clean(filterEnvelope, d.filterEnvelope)
        p.modulationRate = clean(modulationRate, d.modulationRate)
        p.modulation = clean(modulation, d.modulation); p.echo = clean(echo, d.echo)
        return p
    }
}

/// One UI writer, one renderer reader. A bounded coherent read once per buffer;
/// racing writes retain the previous patch. No allocation, locks, or unbounded spin.
final class SynthPatchMailbox: @unchecked Sendable {
    private let sequence = Atomic<UInt64>(0)
    private let first = Atomic<UInt64>(0)
    private let second = Atomic<UInt64>(0)
    init() { store(SynthPatch()) }
    func store(_ value: SynthPatch) {
        let p = value.sanitized
        func byte(_ v: Double, _ shift: Int) -> UInt64 { UInt64((v * 255).rounded()) << shift }
        let a = byte(p.waveform, 0) | byte(p.detune, 8) | byte(p.sub, 16) | byte(p.cutoff, 24)
            | byte(p.resonance, 32) | byte(p.drive, 40) | byte(p.attack, 48) | byte(p.decay, 56)
        let b = byte(p.sustain, 0) | byte(p.release, 8) | byte(p.filterEnvelope, 16)
            | byte(p.modulationRate, 24) | byte(p.modulation, 32) | byte(p.echo, 40) | byte(p.mallet, 48)
        let previous = sequence.load(ordering: .sequentiallyConsistent)
        sequence.store(previous &+ 1, ordering: .sequentiallyConsistent)
        first.store(a, ordering: .sequentiallyConsistent); second.store(b, ordering: .sequentiallyConsistent)
        sequence.store(previous &+ 2, ordering: .sequentiallyConsistent)
    }
    func load(fallback: SynthPatch) -> SynthPatch {
        for _ in 0..<2 {
            let before = sequence.load(ordering: .sequentiallyConsistent)
            if before & 1 != 0 { continue }
            let a = first.load(ordering: .sequentiallyConsistent), b = second.load(ordering: .sequentiallyConsistent)
            guard before == sequence.load(ordering: .sequentiallyConsistent) else { continue }
            func value(_ word: UInt64, _ shift: Int) -> Double { Double((word >> shift) & 255) / 255 }
            var p = SynthPatch()
            p.waveform = value(a, 0); p.detune = value(a, 8); p.sub = value(a, 16); p.cutoff = value(a, 24)
            p.resonance = value(a, 32); p.drive = value(a, 40); p.attack = value(a, 48); p.decay = value(a, 56)
            p.sustain = value(b, 0); p.release = value(b, 8); p.filterEnvelope = value(b, 16)
            p.modulationRate = value(b, 24); p.modulation = value(b, 32); p.echo = value(b, 40); p.mallet = value(b, 48)
            return p
        }
        return fallback
    }
}

struct SynthCoefficients {
    var patch = SynthPatch()
    var barDecay = 0.0
    var attackStep = 0.0, decayCoefficient = 0.0, releaseCoefficient = 0.0
    var detuneRatio = 1.0, cutoffHz = 1000.0, lfoStep = 0.0, dcCoefficient = 0.0
    mutating func update(_ next: SynthPatch, rate: Double, colour: Double) {
        patch = next
        dcCoefficient = exp(-2 * .pi * 10 / rate)
        barDecay = exp(-1 / (rate * 0.105))
        attackStep = 1 / (rate * (0.002 + 1.998 * next.attack * next.attack))
        decayCoefficient = exp(-6 / (rate * (0.04 + 2.96 * next.decay * next.decay)))
        releaseCoefficient = exp(-6 / (rate * (0.018 + 3.982 * next.release * next.release)))
        detuneRatio = pow(2, 18 * next.detune / 1200)
        // Retain the old colour gesture as a small brightness offset, not a pitch control.
        cutoffHz = 70 * pow(200, min(1, max(0, next.cutoff + (colour - 0.35) * 0.18)))
        lfoStep = 2 * .pi * (0.08 * pow(150, next.modulationRate)) / rate
    }
}
