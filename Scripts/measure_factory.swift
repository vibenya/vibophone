import Accelerate
import AVFoundation
import Foundation

// swiftc -O Sources/MusicCore/*.swift Scripts/measure_factory.swift -o /tmp/measure-factory
// /tmp/measure-factory [--wav]
// Each patch gets a fresh preview engine and isolated tonic gesture. The
// measurements are level and spectrum checks, not a listening preference score.
@main
struct MeasureFactory {
    static let directory = URL(fileURLWithPath: "Artifacts/factory-sounds", isDirectory: true)
    static let rate = 48_000
    static let hold = rate * 2
    static let count = hold + rate

    struct Measurement: Encodable {
        let name, role, vibe: String
        let peakDBFS, heldRMSDBFS, first100msDBFS, tailRMSDBFS, spectralCentroidHz: Double
        let nearestInRole: String
        let waveformCorrelation: Double
    }

    static func render(_ sound: FactorySound) -> [Float] {
        let controls = AudioControls()
        controls.setSynthPatch(sound.patch)
        controls.setPlaying(true)
        let melody = SynthRenderer(sampleRate: Double(rate), controls: controls)
        let harmony = HarmonySynth(sampleRate: Double(rate))
        let mix = AutomaticMixProcessor(sampleRate: Double(rate))
        let chord = HarmonyChord(root: 57, minor: false)
        let isHarmony = sound.role == .pad || sound.role == .arp
        let style: HarmonySound = sound.role == .arp ? .arpeggio : .pad
        if isHarmony {
            harmony.setPatch(sound.patch, style: style)
        } else {
            var selection = MelodicRegisterSelection()
            selection.select(sound.role == .bass ? 0 : sound.role == .alto ? 2 : 1, enteringFromHarmony: true)
            controls.noteOn(selection.midi(note: 57, tonic: 57), velocity: 0.64)
        }
        var stereo = [Float]()
        stereo.reserveCapacity(2 * count)
        for frame in 0..<count {
            if frame % 128 == 0 {
                if isHarmony {
                    harmony.prepareBuffer()
                    harmony.setChord(chord, audible: frame < hold, style: style)
                } else {
                    if frame == hold { controls.noteOff() }
                    melody.prepareBuffer()
                }
            }
            let left = isHarmony ? harmony.sample() * 0.65 : melody.sample()
            let right = isHarmony ? harmony.rightSample * 0.65 : melody.rightSample
            precondition(left.isFinite && right.isFinite, "Nonfinite stem: \(sound.name)")
            let (l, r) = isHarmony
                ? mix.process(melodyLeft: 0, melodyRight: 0, harmonyLeft: left, harmonyRight: right)
                : mix.process(melodyLeft: left, melodyRight: right, harmonyLeft: 0, harmonyRight: 0)
            precondition(l.isFinite && r.isFinite && max(abs(l),abs(r)) <= 0.92001, "Bad output: \(sound.name)")
            stereo.append(l)
            stereo.append(r)
        }
        return stereo
    }

    // Energy-weighted spectral centroid for the held portion, Hann windows
    // with 50% overlap. Add the two channel powers to avoid phase cancellation.
    static func centroid(_ pcm: [Float]) -> Double {
        let logSize: vDSP_Length = 12
        let n = 1 << Int(logSize)
        let plan = vDSP_create_fftsetup(logSize, FFTRadix(kFFTRadix2))!
        defer { vDSP_destroy_fftsetup(plan) }
        let window: [Float] = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                                        count: n, isHalfWindow: false)
        var real = [Float](repeating: 0, count: n), imag = real
        var energy = 0.0, moment = 0.0
        for start in stride(from: 0, through: hold - n, by: n/2) {
            for channel in 0...1 {
                for i in 0..<n {
                    real[i] = window[i] * pcm[2 * (start+i) + channel]
                    imag[i] = 0
                }
                real.withUnsafeMutableBufferPointer { re in
                    imag.withUnsafeMutableBufferPointer { im in
                        var bins = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                        vDSP_fft_zip(plan, &bins, 1, logSize, FFTDirection(FFT_FORWARD))
                    }
                }
                for bin in 1..<(n/2) {
                    let power = Double(real[bin] * real[bin] + imag[bin] * imag[bin])
                    energy += power
                    moment += power * Double(bin)
                }
            }
        }
        return moment / max(energy, 1e-20) * Double(rate) / Double(n)
    }

    static func writeWAV(_ pcm: [Float], at url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<count {
            for c in 0...1 { buffer.floatChannelData![c][i] = pcm[2*i+c] }
        }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ])
        try file.write(from: buffer)
    }

    static func main() throws {
        let sounds = FactorySound.all
        precondition(sounds.count == 50)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let samples = sounds.map(render)
        let norms = samples.map { sqrt(vDSP.dot($0, $0)) }
        func db(_ x: Float) -> Double { 20 * log10(Double(max(x, 1e-8))) }
        var report = [Measurement]()
        for (i,sound) in sounds.enumerated() {
            let pcm = samples[i]
            var nearest = "", correlation: Float = -1
            for j in samples.indices where j != i {
                precondition(pcm != samples[j], "Duplicate: \(sound.name) and \(sounds[j].name)")
                if sound.role != sounds[j].role { continue }
                let match = abs(vDSP.dot(pcm, samples[j])) / max(1e-20, norms[i] * norms[j])
                if match > correlation { nearest = sounds[j].name; correlation = match }
            }
            let peak = vDSP.maximumMagnitude(pcm)
            precondition(db(peak) > -60, "Silent: \(sound.name)")
            let held = db(vDSP.rootMeanSquare(pcm.prefix(2 * hold)))
            let brightness = centroid(pcm)
            report.append(Measurement(name: sound.name, role: sound.role.rawValue, vibe: sound.vibe.rawValue,
                                      peakDBFS: db(peak), heldRMSDBFS: held,
                                      first100msDBFS: db(vDSP.rootMeanSquare(pcm.prefix(rate/5))),
                                      tailRMSDBFS: db(vDSP.rootMeanSquare(pcm.suffix(2 * rate))),
                                      spectralCentroidHz: brightness, nearestInRole: nearest,
                                      waveformCorrelation: Double(correlation)))
            if CommandLine.arguments.contains("--wav") {
                try writeWAV(pcm, at: directory.appendingPathComponent(String(format: "%02d.wav", i+1)))
            }
            print(sound.role.rawValue, sound.name, String(format: "%.1f dB peak, %.1f dB RMS, %.0f Hz, r=%.3f", db(peak), held, brightness, correlation), nearest)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: directory.appendingPathComponent("measurements.json"), options: .atomic)
    }
}
