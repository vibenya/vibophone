import Foundation
import Synchronization

/// The audible harmony voice's own pulse. Times are host seconds; periods come
/// from the renderer after motion quantization and the shared playback speed.
public struct HarmonyGrooveSnapshot: Equatable, Sendable {
    public let periodSeconds: Double
    public let phaseSeconds: Double
    public let atTime: Double
    public init(periodSeconds: Double, phaseSeconds: Double, atTime: Double) {
        self.periodSeconds = periodSeconds; self.phaseSeconds = phaseSeconds; self.atTime = atTime
    }
    /// A gentle correction of the closing seam, preserving the performed start
    /// phase and every internal choice. Slow cycles never impose a long wait.
    func alignedDuration(_ duration: Double, minimum: Double, playbackRate: Double, requestedAt: Double) -> Double? {
        guard periodSeconds.isFinite, periodSeconds > 0, atTime.isFinite,
              abs(requestedAt-atTime) <= 0.25, duration >= 0.02 else { return nil }
        let unit = periodSeconds*playbackRate
        let adjusted = (duration/unit).rounded()*unit
        let correction = abs(adjusted-duration)/playbackRate
        guard adjusted.isFinite, adjusted >= 0.02, adjusted > minimum,
              correction <= min(0.15,periodSeconds*0.5)+1e-9 else { return nil }
        return adjusted
    }
}

/// Audio writer, UI reader; fixed storage and bounded coherent reads.
final class HarmonyGrooveMailbox: @unchecked Sendable {
    private let revision = Atomic<UInt64>(0)
    private let period = Atomic<UInt64>(0)
    private let phase = Atomic<UInt64>(0)
    private let time = Atomic<UInt64>(0)
    func store(_ snapshot: HarmonyGrooveSnapshot?) {
        let old = revision.load(ordering:.sequentiallyConsistent)
        revision.store(old &+ 1,ordering:.sequentiallyConsistent)
        period.store((snapshot?.periodSeconds ?? 0).bitPattern,ordering:.sequentiallyConsistent)
        phase.store((snapshot?.phaseSeconds ?? 0).bitPattern,ordering:.sequentiallyConsistent)
        time.store((snapshot?.atTime ?? 0).bitPattern,ordering:.sequentiallyConsistent)
        revision.store(old &+ 2,ordering:.sequentiallyConsistent)
    }
    func load() -> HarmonyGrooveSnapshot? {
        for _ in 0..<2 {
            let before = revision.load(ordering:.sequentiallyConsistent)
            guard before & 1 == 0 else { continue }
            let p = Double(bitPattern:period.load(ordering:.sequentiallyConsistent))
            let phase = Double(bitPattern:phase.load(ordering:.sequentiallyConsistent))
            let time = Double(bitPattern:time.load(ordering:.sequentiallyConsistent))
            guard before == revision.load(ordering:.sequentiallyConsistent) else { continue }
            return p > 0 ? .init(periodSeconds:p,phaseSeconds:phase,atTime:time) : nil
        }
        return nil
    }
}
