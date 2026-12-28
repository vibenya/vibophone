import Foundation
import Synchronization

public enum ArpeggioPattern: Int, Codable, CaseIterable, Sendable {
    case up, down, upDown, outsideIn
}
public enum PadMotion: Int, Codable, CaseIterable, Sendable {
    case sustained, breathe, pulse
}
/// Local musical time, independent of every loop and other instruments.
/// One packed atomic word keeps all performance controls coherent on the audio thread.
public struct HarmonyMotion: Codable, Equatable, Sendable {
    public var rate = 0.55
    public var gate = 0.48
    public var swing = 0.0
    public var octaves = 1
    public var pattern = ArpeggioPattern.up
    public var padMotion = PadMotion.sustained
    public var padRate = 0.35
    public var depth = 0.45
    public var width = 0.70
    public init() {}
    public var sanitized: Self {
        var p = self
        func unit(_ v:Double,_ d:Double) -> Double { v.isFinite ? min(1,max(0,v)) : d }
        p.rate = unit(rate,0.55); p.gate = unit(gate,0.48); p.swing = unit(swing,0)
        p.padRate = unit(padRate,0.35); p.depth = unit(depth,0.45); p.width = unit(width,0.70)
        p.octaves = min(3,max(1,octaves)); return p
    }
    public var stepSeconds: Double { 0.8 * pow(0.1,sanitized.rate) }
    public var padSeconds: Double { 8 * pow(0.0625,sanitized.padRate) }
    public func stepDuration(at step:Int) -> Double { stepSeconds * (1 + (step % 2 == 0 ? 1 : -1)*sanitized.swing*0.45) }
    public var toneCount: Int { sanitized.octaves*3+1 }
    public func tone(at step:Int) -> Int {
        let n = toneCount, s = max(0,step)
        switch pattern {
        case .up: return s%n
        case .down: return n-1-s%n
        case .upDown: let i = s%(2*n-2); return i < n ? i : 2*n-2-i
        case .outsideIn: let i = s%n; return i%2 == 0 ? i/2 : n-1-i/2
        }
    }
    public func padLevel(phase:Double) -> Double {
        let p = sanitized
        let wave: Double
        switch padMotion {
        case .sustained: return 1
        case .breathe: wave = 0.5-0.5*cos(2 * .pi * phase)
        case .pulse: wave = pow(0.5+0.5*cos(2 * .pi * phase),4)
        }
        return 1-p.depth+p.depth*wave
    }
}
final class HarmonyMotionMailbox: @unchecked Sendable {
    private let word = Atomic<UInt64>(0)
    init() { store(HarmonyMotion()) }
    func store(_ value:HarmonyMotion) {
        let p = value.sanitized
        func b(_ v:Double,_ s:Int) -> UInt64 { UInt64((v*127).rounded()) << s }
        let packed = b(p.rate,0) | b(p.gate,7) | b(p.swing,14) | b(p.padRate,21) | b(p.depth,28) | b(p.width,35)
            | UInt64(p.octaves-1)<<42 | UInt64(p.pattern.rawValue)<<44 | UInt64(p.padMotion.rawValue)<<46
        word.store(packed,ordering:.releasing)
    }
    func load() -> HarmonyMotion {
        let w = word.load(ordering:.acquiring)
        func v(_ s:Int) -> Double { Double((w>>s)&127)/127 }
        var p = HarmonyMotion()
        p.rate = v(0); p.gate = v(7); p.swing = v(14); p.padRate = v(21); p.depth = v(28); p.width = v(35)
        p.octaves = Int((w>>42)&3)+1
        p.pattern = ArpeggioPattern(rawValue:Int((w>>44)&3)) ?? .up
        p.padMotion = PadMotion(rawValue:Int((w>>46)&3)) ?? .sustained
        return p
    }
}
