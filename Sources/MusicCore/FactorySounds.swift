enum SoundRole: String, CaseIterable, Sendable {
    case bass, tenor, alto, pad, arp
}

enum SoundVibe: String, CaseIterable, Sendable {
    case ambient, analog, tripHop, minimal
}

/// Original settings for VintageVoice. Only timbre is stored here, so choosing
/// a sound never imposes a tempo, chord, register, groove or playback level.
struct FactorySound: Equatable, Sendable {
    let name: String
    let role: SoundRole
    let vibe: SoundVibe
    let patch: SynthPatch

    // Whole knob percentages, grouped in signal order. An omitted sweep
    // disables the LFO and echo. Harmony has its own chorus and no echo bus.
    private init(_ name: String, _ role: SoundRole, _ vibe: SoundVibe,
                 osc: (wave: Double, detune: Double, sub: Double),
                 filter: (cut: Double, resonance: Double, drive: Double, envelope: Double),
                 adsr: (attack: Double, decay: Double, sustain: Double, release: Double),
                 lfo: (rate: Double, depth: Double) = (30, 0), echo: Double = 0, mallet: Double = 0) {
        self.name = name
        self.role = role
        self.vibe = vibe
        var p = SynthPatch()
        p.waveform = osc.wave / 100
        p.detune = osc.detune / 100
        p.sub = osc.sub / 100
        p.cutoff = filter.cut / 100
        p.resonance = filter.resonance / 100
        p.drive = filter.drive / 100
        p.filterEnvelope = filter.envelope / 100
        p.attack = adsr.attack / 100
        p.decay = adsr.decay / 100
        p.sustain = adsr.sustain / 100
        p.release = adsr.release / 100
        p.modulationRate = lfo.rate / 100
        p.modulation = lfo.depth / 100
        p.echo = echo / 100
        p.mallet = mallet / 100
        patch = p
    }

    static let all: [FactorySound] = [
        // Bass. A fast envelope opens the low-pass on impact, leaving room
        // above the sustained fundamental for a second voice.
        .init("Trip Hop Bass", .bass, .tripHop, osc: (39, 8, 61), filter: (24, 33, 45, 70), adsr: (3, 31, 59, 23), echo: 6),
        .init("Dusty Pluck", .bass, .tripHop, osc: (47, 12, 41), filter: (26, 47, 37, 84), adsr: (0, 27, 24, 16)),
        .init("Dub Pressure", .bass, .tripHop, osc: (4, 0, 100), filter: (29, 11, 25, 16), adsr: (8, 42, 77, 32), echo: 24),
        .init("Broken Speaker", .bass, .tripHop, osc: (91, 23, 18), filter: (35, 44, 80, 29), adsr: (1, 21, 46, 9), lfo: (63, 24)),
        .init("Slow Wobble", .bass, .tripHop, osc: (50, 36, 54), filter: (25, 66, 35, 23), adsr: (11, 38, 77, 25), lfo: (52, 78)),

        .init("Hard Bass", .bass, .analog, osc: (78, 13, 35), filter: (48, 37, 87, 72), adsr: (0, 24, 53, 12)),
        .init("Rubber Ladder", .bass, .analog, osc: (98, 3, 24), filter: (18, 79, 27, 92), adsr: (4, 35, 40, 19)),
        .init("Round Vintage", .bass, .analog, osc: (30, 19, 42), filter: (34, 15, 29, 34), adsr: (6, 43, 75, 22)),
        .init("Twin Saw", .bass, .analog, osc: (49, 77, 15), filter: (49, 26, 41, 18), adsr: (10, 39, 68, 27), lfo: (16, 20)),

        .init("Tidal Drone", .bass, .ambient, osc: (46, 52, 55), filter: (26, 31, 29, 14), adsr: (46, 64, 87, 71), lfo: (6, 48), echo: 21),
        .init("Soft Sonar", .bass, .ambient, osc: (0, 2, 20), filter: (46, 19, 17, 44), adsr: (3, 56, 23, 48), echo: 58),
        .init("Hollow Current", .bass, .ambient, osc: (86, 28, 9), filter: (29, 55, 14, 33), adsr: (27, 53, 65, 53), lfo: (29, 36), echo: 29),

        .init("Muted Cello", .bass, .minimal, osc: (38, 16, 12), filter: (44, 12, 22, 18), adsr: (23, 51, 72, 39), lfo: (20, 7), echo: 11),
        .init("Wood Pizz", .bass, .minimal, osc: (13, 0, 37), filter: (37, 39, 26, 81), adsr: (0, 39, 10, 23), echo: 8),

        // Tenor. More upper partials for legato lines, with space between
        // the transient and the quiet held tone of the keyboard patches.
        .init("Warm Ribbon", .tenor, .analog, osc: (45, 28, 10), filter: (55, 29, 37, 30), adsr: (7, 42, 73, 32), echo: 22),
        .init("Square Reed", .tenor, .analog, osc: (100, 4, 0), filter: (46, 19, 12, 17), adsr: (13, 29, 62, 18), lfo: (78, 8), echo: 8),
        .init("Resin Brass", .tenor, .analog, osc: (53, 53, 26), filter: (31, 51, 48, 77), adsr: (20, 34, 58, 24), echo: 14),

        .init("Tape Keys", .tenor, .tripHop, osc: (19, 48, 22), filter: (47, 24, 38, 36), adsr: (5, 58, 26, 37), lfo: (39, 22), echo: 27),
        .init("Shadow Pulse", .tenor, .tripHop, osc: (83, 43, 42), filter: (27, 54, 53, 56), adsr: (4, 38, 44, 37), lfo: (37, 46), echo: 32),

        .init("Rain Glass", .tenor, .ambient, osc: (5, 31, 4), filter: (73, 19, 9, 24), adsr: (8, 65, 31, 72), echo: 67),
        .init("Wide Horizon", .tenor, .ambient, osc: (49, 65, 31), filter: (44, 34, 18, 36), adsr: (39, 56, 76, 80), lfo: (11, 42), echo: 43),

        .init("Felt Keys", .tenor, .minimal, osc: (9, 4, 13), filter: (46, 9, 15, 52), adsr: (2, 68, 16, 43), echo: 13),
        .init("Chamber Bow", .tenor, .minimal, osc: (43, 21, 2), filter: (54, 22, 20, 19), adsr: (22, 35, 72, 32), lfo: (70, 5), echo: 8),
        .init("Felt Vibes", .tenor, .minimal, osc: (2, 0, 0), filter: (66, 6, 4, 33), adsr: (1, 96, 7, 77), lfo: (73, 8), echo: 17, mallet: 97),

        // Alto. Higher cutoff floors keep the top of the register playable.
        .init("Ice Bell", .alto, .ambient, osc: (1, 18, 6), filter: (79, 29, 8, 35), adsr: (2, 59, 17, 68), echo: 62),
        .init("Northern Veil", .alto, .ambient, osc: (41, 44, 39), filter: (53, 14, 16, 24), adsr: (34, 55, 72, 72), lfo: (18, 26), echo: 37),
        .init("Air Column", .alto, .ambient, osc: (95, 10, 7), filter: (46, 35, 6, 29), adsr: (17, 38, 63, 52), lfo: (47, 17), echo: 46),

        .init("Amber Lead", .alto, .analog, osc: (48, 22, 19), filter: (66, 25, 26, 21), adsr: (6, 36, 65, 22), echo: 15),
        .init("Sprout Whistle", .alto, .analog, osc: (95, 4, 0), filter: (50, 48, 10, 47), adsr: (7, 22, 57, 17), lfo: (80, 9), echo: 14),

        .init("Vinyl Flute", .alto, .tripHop, osc: (6, 35, 35), filter: (48, 23, 34, 30), adsr: (14, 42, 46, 34), lfo: (44, 17), echo: 24),
        .init("Neon Stab", .alto, .tripHop, osc: (82, 16, 47), filter: (51, 48, 29, 62), adsr: (0, 27, 19, 18), echo: 42),

        .init("Glass Vibes", .alto, .minimal, osc: (7, 0, 0), filter: (78, 8, 3, 32), adsr: (0, 77, 6, 63), lfo: (77, 12), echo: 22, mallet: 90),
        .init("Solo Viola", .alto, .minimal, osc: (40, 9, 14), filter: (60, 17, 16, 12), adsr: (20, 45, 69, 34), lfo: (72, 6), echo: 9),

        // Three simultaneous tones. Leave the low octave clear for bass.
        .init("Glacial Choir", .pad, .ambient, osc: (30, 53, 0), filter: (51, 23, 12, 24), adsr: (46, 69, 84, 83), lfo: (7, 38)),
        .init("Slow Aurora", .pad, .ambient, osc: (51, 39, 0), filter: (39, 35, 18, 30), adsr: (63, 56, 76, 96), lfo: (8, 42)),
        .init("Cloud Organ", .pad, .ambient, osc: (94, 8, 6), filter: (41, 11, 6, 10), adsr: (17, 33, 66, 57), lfo: (33, 14)),

        .init("String Machine", .pad, .analog, osc: (50, 62, 0), filter: (57, 17, 14, 12), adsr: (23, 44, 75, 47), lfo: (66, 7)),
        .init("Soft Brass", .pad, .analog, osc: (48, 14, 13), filter: (34, 29, 42, 69), adsr: (16, 38, 62, 31)),

        .init("Smoked Chords", .pad, .tripHop, osc: (17, 36, 9), filter: (37, 22, 30, 39), adsr: (8, 61, 43, 49), lfo: (34, 26)),
        .init("Dub Stab", .pad, .tripHop, osc: (84, 23, 0), filter: (29, 54, 26, 73), adsr: (1, 33, 21, 23)),

        .init("Quiet Quartet", .pad, .minimal, osc: (42, 15, 0), filter: (47, 14, 14, 24), adsr: (25, 46, 69, 42)),
        .init("Piano Haze", .pad, .minimal, osc: (7, 5, 7), filter: (54, 10, 17, 39), adsr: (3, 80, 15, 61)),

        // Short gates. Even the softer attacks speak within one step.
        .init("Star Drops", .arp, .ambient, osc: (4, 19, 0), filter: (72, 21, 13, 26), adsr: (4, 37, 38, 47)),
        .init("Silver Mist", .arp, .ambient, osc: (49, 47, 0), filter: (43, 31, 17, 32), adsr: (12, 31, 54, 41), lfo: (23, 28)),

        .init("Ladder Pluck", .arp, .analog, osc: (50, 8, 12), filter: (28, 68, 38, 93), adsr: (0, 24, 17, 12)),
        .init("Pocket Pulse", .arp, .analog, osc: (98, 2, 1), filter: (54, 20, 9, 16), adsr: (3, 23, 43, 13)),

        .init("Tape Marimba", .arp, .tripHop, osc: (15, 26, 38), filter: (39, 29, 42, 54), adsr: (2, 29, 14, 21)),
        .init("Dirty Switch", .arp, .tripHop, osc: (87, 18, 13), filter: (32, 42, 57, 74), adsr: (0, 18, 18, 7), lfo: (46, 33)),

        .init("Birch Mallet", .arp, .minimal, osc: (8, 0, 0), filter: (64, 12, 22, 36), adsr: (0, 26, 8, 14)),
        .init("Harp Thread", .arp, .minimal, osc: (36, 7, 0), filter: (58, 25, 16, 48), adsr: (2, 42, 23, 28))
    ]
}
