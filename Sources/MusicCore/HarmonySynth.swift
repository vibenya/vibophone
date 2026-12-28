import Foundation

public enum HarmonySound: Int, CaseIterable, Codable, Sendable { case pad, arpeggio }

extension SynthPatch {
    /// Original two-oscillator poly-synth voicing, late-1970s/early-1980s family.
    public static var harmonyPad: SynthPatch {
        var p = SynthPatch()
        p.waveform = 0.50; p.detune = 0.18; p.sub = 0
        p.cutoff = 0.48; p.resonance = 0.10; p.drive = 0.08
        p.attack = 0.33; p.decay = 0.45; p.sustain = 0.74; p.release = 0.55
        p.filterEnvelope = 0.12; p.modulationRate = 0.18; p.modulation = 0.06; p.echo = 0
        return p
    }
    /// A distinct plucky voice rather than a variation of the pad: controlled
    /// pulse content, a short amplitude envelope, a snappy filter envelope over a
    /// darker base cutoff, restrained analogue movement and no echo, so repeated
    /// steps keep their rhythmic definition. Warm and slightly idiosyncratic
    /// vintage electronics as inspiration, not a branded emulation.
    public static var harmonyArpeggio: SynthPatch {
        var p = SynthPatch()
        p.waveform = 0.80; p.detune = 0.10; p.sub = 0
        p.cutoff = 0.44; p.resonance = 0.30; p.drive = 0.17
        p.attack = 0.004; p.decay = 0.14; p.sustain = 0.10; p.release = 0.09
        p.filterEnvelope = 0.52; p.modulationRate = 0.42; p.modulation = 0.04; p.echo = 0
        return p
    }
}

/// Audio-thread-owned polyphonic pad / ascending arpeggiator. The three tones
/// are chosen by the player; arp merely repeats them at its own local rate.
/// Shared VintageVoice DSP plus a short modulated stereo chorus, no dependency
/// or branded circuit-emulation claim. All storage allocated at initialization.
public final class HarmonySynth {
    private let rate: Double
    private var voices = [VintageVoice(),VintageVoice(),VintageVoice()]
    private var coefficients = SynthCoefficients()
    private var chord: HarmonyChord?
    private var sounding = false
    private var style = HarmonySound.pad
    private var revision: UInt64 = 0
    private var lfoPhase = 0.0, chorusPhase = 0.0
    private var arpFrame = 0, arpStep = 0
    private var playbackRate = 1.0, audioTime = 0.0
    private let grooveMailbox = HarmonyGrooveMailbox()
    public var grooveSnapshot: HarmonyGrooveSnapshot? { grooveMailbox.load() }
    private var arpPeriod: Int
    private var motion = HarmonyMotion()
    private let motionMailbox = HarmonyMotionMailbox()
    private var padPhase = 0.0, padLevel = 1.0, padIncrement = 0.0
    public private(set) var triggeredSteps = 0
    public private(set) var lastArpeggioNote = 0
    public func setMotion(_ value: HarmonyMotion) { motionMailbox.store(value) }
    /// A light accent on the downbeat and a little analogue detune per step.
    private static let arpVelocity = [92.0,62.0,74.0,66.0]
    private static let arpExpression = [0.55,0.34,0.44,0.38]
    private static let arpDrift = [0.0,0.05,-0.035,0.022]
    private let padMailbox = SynthPatchMailbox()
    private let arpMailbox = SynthPatchMailbox()
    private var padPatch = SynthPatch.harmonyPad
    private var arpPatch = SynthPatch.harmonyArpeggio
    private var chorus: UnsafeMutablePointer<Double>
    private let chorusCount: Int
    private var chorusIndex = 0
    public private(set) var rightSample: Float = 0
    public init(sampleRate: Double) {
        rate = sampleRate.isFinite ? max(8000,sampleRate) : 48000
        arpPeriod = Int(rate * 0.24)
        chorusCount = Int(rate*0.04)+4
        chorus = .allocate(capacity:chorusCount); chorus.initialize(repeating:0,count:chorusCount)
        padMailbox.store(.harmonyPad); arpMailbox.store(.harmonyArpeggio)
        coefficients.update(.harmonyPad,rate:rate,colour:0.35)
    }
    /// UI thread. Sound design for one harmony style; it never changes which
    /// notes are chosen, only how they sound.
    public func setPatch(_ patch: SynthPatch, style: HarmonySound) {
        (style == .pad ? padMailbox : arpMailbox).store(patch)
    }
    /// Once per audio buffer, outside the per-frame loop: a bounded coherent
    /// read of both patches and, at most, one coefficient recomputation.
    public func prepareBuffer(atTime: Double? = nil, playbackRate: Double = 1) {
        if let atTime, atTime.isFinite { audioTime = atTime }
        self.playbackRate = playbackRate.isFinite ? min(2,max(0.5,playbackRate)) : 1
        motion = motionMailbox.load()
        padIncrement = self.playbackRate/(rate*motion.padSeconds)
        let nextPeriod = max(1,Int(rate*motion.stepDuration(at:arpStep)/self.playbackRate))
        if nextPeriod != arpPeriod {
            arpFrame = Int((Double(arpFrame)*Double(nextPeriod)/Double(arpPeriod)).rounded())
        }
        arpPeriod = nextPeriod
        padPatch = padMailbox.load(fallback:padPatch)
        arpPatch = arpMailbox.load(fallback:arpPatch)
        let active = style == .pad ? padPatch : arpPatch
        if active != coefficients.patch { coefficients.update(active,rate:rate,colour:0.35) }
        publishGroove()
    }
    private func publishGroove() {
        guard sounding else { grooveMailbox.store(nil); return }
        if style == .arpeggio {
            let even = max(1,Int(rate*motion.stepDuration(at:0)/playbackRate))
            let odd = max(1,Int(rate*motion.stepDuration(at:1)/playbackRate))
            let swing = even != odd
            let frames = swing ? even+odd : even
            let elapsed = (swing && arpStep%2 != 0 ? even : 0)+arpFrame
            grooveMailbox.store(.init(periodSeconds:Double(frames)/rate,
                                      phaseSeconds:Double(elapsed%frames)/rate,atTime:audioTime))
        } else if motion.padMotion != .sustained && motion.depth > 0.02 {
            let period = motion.padSeconds/playbackRate
            grooveMailbox.store(.init(periodSeconds:period,phaseSeconds:padPhase*period,atTime:audioTime))
        } else { grooveMailbox.store(nil) }
    }
    deinit { chorus.deinitialize(count:chorusCount); chorus.deallocate() }
    public func setChord(_ next: HarmonyChord, audible: Bool, style: HarmonySound = .pad) {
        guard next != chord || audible != sounding || style != self.style else { return }
        // A chord gesture changes the upcoming tones, never the local pulse.
        // The currently sounding step keeps its envelope and original pitch.
        if audible && sounding && style == self.style {
            chord = next
            if style == .pad { for i in 0..<3 { trigger(i,note:next.note(at:i)) } }
            publishGroove()
            return
        }
        chord = next; sounding = audible; self.style = style; arpFrame = 0; arpStep = 0; padPhase = 0
        coefficients.update(style == .pad ? padPatch : arpPatch,rate:rate,colour:0.35)
        if audible && style == .pad { for i in 0..<3 { trigger(i,note:next.note(at:i)) } }
        else {
            for i in 0..<3 { voices[i].releaseForLoopTail() }
            if audible { arpeggiate(next) }
        }
        publishGroove()
    }
    private func trigger(_ voice: Int, note: Int, velocity: Double = 70, expression: Double = 0.4, drift: Double = 0) {
        revision = (revision &+ 1) & 0xFFFFFF
        let word = (revision << 16) | (UInt64(min(127,max(1,velocity))) << 8) | 128 | UInt64(min(127,max(24,note)))
        voices[voice].update(noteWord:word,bend:drift,expression:expression,playing:true)
    }
    /// One step of the local repeat. The player chose the chord; this only
    /// restates it at its own rate, with a light accent and a little drift.
    private func arpeggiate(_ chord: HarmonyChord) {
        let index = arpStep % 4
        lastArpeggioNote = chord.note(at:motion.tone(at:arpStep))
        triggeredSteps += 1
        arpPeriod = max(1,Int(rate*motion.stepDuration(at:arpStep)/playbackRate))
        trigger(arpStep % 3,note:lastArpeggioNote,
                velocity:Self.arpVelocity[index],expression:Self.arpExpression[index],drift:Self.arpDrift[index])
    }
    private func delayed(_ seconds: Double) -> Double {
        let offset = seconds*rate, whole = Int(offset), fraction = offset-Double(whole)
        let first = (chorusIndex-whole+chorusCount)%chorusCount
        let second = (first-1+chorusCount)%chorusCount
        return chorus[first]*(1-fraction)+chorus[second]*fraction
    }
    /// Audio thread, after setting the chord for this frame. The initial
    /// attack belongs to setChord; this property describes subsequent pulses.
    public var arpeggioAttackDue: Bool {
        sounding && style == .arpeggio && arpFrame >= arpPeriod
    }

    @inline(__always) public func sample() -> Float { sample(arpeggioChord: nil) }

    /// An override applies to the pitch of this attack only.
    public func sample(arpeggioChord: HarmonyChord?) -> Float {
        audioTime += 1/rate
        if sounding && style == .arpeggio, let chord {
            if arpFrame >= arpPeriod {
                voices[arpStep%3].releaseForLoopTail()
                arpFrame = 0; arpStep = (arpStep+1)%2520
                arpeggiate(arpeggioChord ?? chord)
            }
            // A short gate keeps the steps separate instead of blurring together.
            if arpFrame >= Int(Double(arpPeriod)*max(0.05,motion.gate)) { voices[arpStep%3].releaseForLoopTail() }
            arpFrame += 1
        }
        lfoPhase += coefficients.lfoStep; if lfoPhase >= 2 * .pi { lfoPhase -= 2 * .pi }
        chorusPhase += 2 * .pi * 0.31 / rate; if chorusPhase >= 2 * .pi { chorusPhase -= 2 * .pi }
        let lfo = sin(lfoPhase)
        var dry = 0.0
        for i in 0..<3 { dry += voices[i].sample(rate:rate,parameters:coefficients,lfo:lfo) }
        chorus[chorusIndex] = dry
        let leftWet = delayed(0.014+0.003*sin(chorusPhase))
        let rightWet = delayed(0.019+0.003*sin(chorusPhase + .pi/2))
        chorusIndex = (chorusIndex+1)%chorusCount
        // The pad wants width; the arpeggio wants to stay dry and articulate.
        padPhase += padIncrement; if padPhase >= 1 { padPhase -= 1 }
        let targetLevel = style == .pad ? motion.padLevel(phase:padPhase) : 1
        padLevel += (targetLevel-padLevel)*0.003
        let wet = style == .arpeggio ? 0.17 : motion.width*0.40
        // One short arp voice needs more body beside three sustained pad
        // voices. Preserve its accents and silences with fixed level trim.
        let outputGain = style == .arpeggio ? 0.88 : 0.40
        rightSample = Float((dry*(1-wet)+rightWet*wet)*outputGain*padLevel)
        return Float((dry*(1-wet)+leftWet*wet)*outputGain*padLevel)
    }
}
