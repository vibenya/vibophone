import Foundation

/// Final output bus, AFTER capture and the sum of live, harmony, loops and preview.
/// Audio-thread owned. Fixed scalar state; no allocation, lock, FFT or lookahead.
/// This controls spectral buildup and sample peaks, not incompatible pitches.
public final class AutomaticMixProcessor {
    private let bandB: Double
    private let bandA1: Double
    private let bandA2: Double
    private let attack: Double
    private let release: Double
    private let smoothing: Double
    private let limiterRelease: Double
    private var leftBand = BandState()
    private var rightBand = BandState()
    private var energy = 0.0
    private var reduction = 0.0
    private var gain = 1.0
    private let lowDetectorCoefficient: Double
    private let harmonyBodyCoefficient: Double
    private let bodyAttack: Double
    private let bodyRelease: Double
    private var melodyLowL = 0.0, melodyLowR = 0.0
    private var melodyDetectorL = 0.0, melodyDetectorR = 0.0
    private var harmonyLowL = 0.0, harmonyLowR = 0.0
    private var bassEnergy = 0.0
    private var bodyReduction = 0.0

    public init(sampleRate: Double) {
        let rate = sampleRate.isFinite ? max(8000, sampleRate) : 48000
        // Constant-peak bandpass, broad low-mid region centred on 330 Hz.
        // Subtracting up to 0.292 of it gives a maximum 3 dB bell cut.
        let omega = 2 * Double.pi * 330 / rate
        let alpha = sin(omega) / (2 * 0.65)
        bandB = alpha / (1 + alpha)
        bandA1 = -2 * cos(omega) / (1 + alpha)
        bandA2 = (1 - alpha) / (1 + alpha)
        attack = 1 - exp(-1 / (rate * 0.04))
        release = 1 - exp(-1 / (rate * 0.25))
        smoothing = 1 - exp(-1 / (rate * 0.02))
        limiterRelease = 1 - exp(-1 / (rate * 0.15))
        lowDetectorCoefficient = 1 - exp(-2 * .pi * 140 / rate)
        harmonyBodyCoefficient = 1 - exp(-2 * .pi * 200 / rate)
        bodyAttack = 1 - exp(-1 / (rate * 0.07))
        bodyRelease = 1 - exp(-1 / (rate * 0.35))
    }

    public func process(melodyLeft: Float, melodyRight: Float, harmonyLeft: Float, harmonyRight: Float) -> (Float, Float) {
        let ml = melodyLeft.isFinite ? Double(melodyLeft) : 0
        let mr = melodyRight.isFinite ? Double(melodyRight) : 0
        let hl = harmonyLeft.isFinite ? Double(harmonyLeft) : 0
        let hr = harmonyRight.isFinite ? Double(harmonyRight) : 0
        melodyLowL += (ml - melodyLowL) * lowDetectorCoefficient
        melodyLowR += (mr - melodyLowR) * lowDetectorCoefficient
        melodyDetectorL += (melodyLowL - melodyDetectorL) * lowDetectorCoefficient
        melodyDetectorR += (melodyLowR - melodyDetectorR) * lowDetectorCoefficient
        harmonyLowL += (hl - harmonyLowL) * harmonyBodyCoefficient
        harmonyLowR += (hr - harmonyLowR) * harmonyBodyCoefficient
        let power = max(melodyDetectorL * melodyDetectorL, melodyDetectorR * melodyDetectorR)
        bassEnergy += (power - bassEnergy) * (power > bassEnergy ? bodyAttack : bodyRelease)
        // A stereo-linked, shallow low shelf in the accompaniment gives an
        // actually sounding low melody room. A selected register alone does
        // nothing; quiet or high voices leave the original balance intact.
        let target = min(0.38, max(0, (sqrt(max(0, bassEnergy)) - 0.0085) / 0.045 * 0.38))
        bodyReduction += (target - bodyReduction) * (target > bodyReduction ? bodyAttack : bodyRelease)
        return process(left: Float(ml + hl - harmonyLowL * bodyReduction),
                       right: Float(mr + hr - harmonyLowR * bodyReduction))
    }

    public func process(left: Float, right: Float) -> (Float, Float) {
        let l = left.isFinite ? Double(left) : 0
        let r = right.isFinite ? Double(right) : 0
        let lowL = leftBand.sample(l, b: bandB, a1: bandA1, a2: bandA2)
        let lowR = rightBand.sample(r, b: bandB, a1: bandA1, a2: bandA2)
        let power = max(lowL * lowL, lowR * lowR)
        energy += (power - energy) * (power > energy ? attack : release)
        // Quiet passages are exactly dry; dense passages gradually reach the cap.
        let target = min(0.292, max(0, (sqrt(max(0, energy)) - 0.12) * 1.5))
        reduction += (target - reduction) * smoothing
        let equalizedL = l - lowL * reduction
        let equalizedR = r - lowR * reduction
        let peak = max(abs(equalizedL), abs(equalizedR))
        let desiredGain = peak > 0.92 ? 0.92 / peak : 1
        // Stereo-linked instantaneous protection, gradual recovery. No makeup gain.
        // A sample-peak ceiling, not an oversampled true-peak mastering limiter.
        gain = desiredGain < gain ? desiredGain : gain + (desiredGain - gain) * limiterRelease
        return (Float(equalizedL * gain), Float(equalizedR * gain))
    }
}

private struct BandState {
    var z1 = 0.0
    var z2 = 0.0
    @inline(__always) mutating func sample(_ input: Double, b: Double, a1: Double, a2: Double) -> Double {
        let output = b * input + z1
        z1 = -a1 * output + z2
        z2 = -b * input - a2 * output
        return output
    }
}
