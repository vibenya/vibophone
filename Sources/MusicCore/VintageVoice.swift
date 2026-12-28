import Foundation

/// Original subtractive voice: two bandlimited oscillators, optional sub, ADSR,
/// saturated four-pole resonant low pass. 2× internal rate reduces nonlinear aliasing.
/// It evokes a vintage instrument; it is not a circuit-accurate branded emulation.
struct VintageVoice {
    /// Time constant of a legato pitch revision: audible as one note bending to
    /// the next, short enough that a quick run still reads as separate notes.
    static let glideSeconds = 0.018
    private var revision: UInt64 = 0
    private var gate = false
    private var pitch = 57.0, targetPitch = 57.0
    private var velocity = 0.8
    private var bend = 0.0, targetBend = 0.0
    private var expression = 0.45, targetExpression = 0.45
    private var phase = 0.0, secondPhase = 0.217, subPhase = 0.0
    private var mallet = 0.0, strike = 0.0, barPhase = 0.0
    private var envelope = 0.0
    private var attacking = false
    private var pole1 = 0.0, pole2 = 0.0, pole3 = 0.0, pole4 = 0.0
    private var filterCoefficient = 0.08, targetFilterCoefficient = 0.08
    private var waveform = 0.48, detuneRatio = 1.0, sub = 0.0, drive = 0.22, resonance = 0.24
    private var baseIncrement = 0.0
    private var controlTick = 0
    private var previousFiltered = 0.0, dcOutput = 0.0
    var loopTailEnvelopeIsQuiet: Bool { envelope*velocity < 0.00001 }
    mutating func releaseForLoopTail() { gate = false; attacking = false }
    mutating func update(noteWord: UInt64, bend: Double, expression: Double, playing: Bool) {
        let requestedGate = playing && noteWord & 128 != 0
        let midi = Double(Int(noteWord & 127))
        let newRevision = (noteWord >> 16) & 0xFFFFFF != revision
        if newRevision {
            revision = (noteWord >> 16) & 0xFFFFFF
            pitch = midi; targetPitch = midi
            velocity = Double((noteWord >> 8) & 127) / 127
            self.bend = 0
            gate = requestedGate
            attacking = gate
            if gate { strike = 1 }
            controlTick = 0
        } else {
            gate = requestedGate
        }
        if !newRevision, gate, midi != targetPitch {
            // Legato: the same contact revises its own note. Pitch glides in the
            // semitone domain; amplitude and filter attack are never restarted.
            targetPitch = midi
        }
        targetBend = bend.isFinite ? bend : 0
        targetExpression = expression.isFinite ? expression : 0.45
    }
    @inline(__always) private func saturate(_ x: Double) -> Double { x / (1 + abs(x)) }
    @inline(__always) private func blep(_ t: Double, _ width: Double) -> Double {
        if t < width { let v = t / width; return v + v - v * v - 1 }
        if t > 1 - width { let v = (t - 1) / width; return v * v + v + v + 1 }
        return 0
    }
    @inline(__always) private func oscillator(_ t: Double, step: Double) -> Double {
        let triangle = 1 - 4 * abs(t - 0.5)
        let saw = 2 * t - 1 - blep(t, step)
        let pulse = (t < 0.5 ? 1.0 : -1.0) + blep(t, step) - blep(t < 0.5 ? t + 0.5 : t - 0.5, step)
        if waveform < 0.5 { return triangle * (1 - 2 * waveform) + saw * 2 * waveform }
        return saw * (2 - 2 * waveform) + pulse * (2 * waveform - 1)
    }
    mutating func sample(rate: Double, parameters: SynthCoefficients, lfo: Double) -> Double {
        let p = parameters.patch
        bend += (targetBend - bend) * 0.006
        expression += (targetExpression - expression) * 0.003
        waveform += (p.waveform - waveform) * 0.003
        detuneRatio += (parameters.detuneRatio - detuneRatio) * 0.003
        sub += (p.sub - sub) * 0.003
        drive += (p.drive - drive) * 0.003
        resonance += (p.resonance - resonance) * 0.003
        if gate {
            if attacking {
                envelope = min(1, envelope + parameters.attackStep)
                if envelope >= 1 { attacking = false }
            } else { envelope = p.sustain + (envelope - p.sustain) * parameters.decayCoefficient }
        } else { envelope *= parameters.releaseCoefficient }
        if envelope < 0.0000001 {
            envelope = 0; pole1 = 0; pole2 = 0; pole3 = 0; pole4 = 0
            previousFiltered = 0; dcOutput = 0
            return 0
        }
        if controlTick == 0 {
            pitch += (targetPitch - pitch) * min(1, 16 / (rate * Self.glideSeconds))
            baseIncrement = min(0.225, 440 * pow(2, (pitch + bend - 69) / 12) / (2 * rate))
            let octaves = envelope * p.filterEnvelope * 3 + lfo * p.modulation * 2 + (expression - 0.45) * 0.7
            let cutoff = min(rate * 0.18, max(35, parameters.cutoffHz * pow(2, octaves)))
            targetFilterCoefficient = 1 - exp(-2 * .pi * cutoff / (2 * rate))
        }
        controlTick = (controlTick + 1) & 15
        filterCoefficient += (targetFilterCoefficient - filterCoefficient) * 0.008
        // The soft fundamental outlasts two bright, rapidly damped bar modes.
        // Leave the original oscillator path untouched for all legacy sounds.
        if mallet != p.mallet {
            mallet += (p.mallet - mallet) * 0.012
            if abs(mallet - p.mallet) < 0.00001 { mallet = p.mallet }
        }
        if strike > 0.000001 { strike *= parameters.barDecay } else { strike = 0 }
        var output = 0.0
        for _ in 0..<2 {
            let increment2 = min(0.225, baseIncrement * detuneRatio)
            phase += baseIncrement; if phase >= 1 { phase -= 1 }
            secondPhase += increment2; if secondPhase >= 1 { secondPhase -= 1 }
            subPhase += baseIncrement * 0.5; if subPhase >= 1 { subPhase -= 1 }
            let bassSub = sub * 0.55
            var oscillators = oscillator(phase, step: baseIncrement) * 0.72 + oscillator(secondPhase, step: increment2) * 0.28
                + sin(2 * .pi * subPhase) * bassSub
            if mallet > 0 {
                var bar = 0.68 * sin(2 * .pi * phase)
                if baseIncrement * 4 < 0.21 {
                    bar += 0.27 * strike * sin(8 * .pi * phase)
                }
                if baseIncrement * 9.7 < 0.21 {
                    barPhase += baseIncrement * 9.7
                    if barPhase >= 1 { barPhase -= 1 }
                    bar += 0.13 * strike * strike * sin(2 * .pi * barPhase)
                }
                bar *= 0.92 + 0.08 * lfo
                oscillators += mallet * (bar - oscillators)
            }
            let input = saturate(oscillators * (1 + drive * 4) - pole4 * resonance * 3.6)
            pole1 += filterCoefficient * (input - pole1)
            pole2 += filterCoefficient * (pole1 - pole2)
            pole3 += filterCoefficient * (pole2 - pole3)
            pole4 += filterCoefficient * (pole3 - pole4)
            output += pole4
        }
        let filtered = output * 0.5
        dcOutput = filtered - previousFiltered + parameters.dcCoefficient * dcOutput
        previousFiltered = filtered
        return dcOutput * envelope * velocity * (0.62 + resonance * 0.3)
    }
}
