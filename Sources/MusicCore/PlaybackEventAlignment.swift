import Foundation

/// Audio-thread lookahead. Missing/unsafe candidates never move a clock.
public struct PlaybackAttack {
    public var frames:Int
    public var spacing:Int
    public var canAdvance: Bool
    public static let none = PlaybackAttack(frames:Int.max,spacing:0)
    public init(frames:Int,spacing:Int,canAdvance:Bool = true) {
        self.frames = frames; self.spacing = spacing; self.canAdvance = canAdvance
    }
}

/// Coalesce isolated attacks across parts by at most 12 ms. Playback positions,
/// live input and recorded events are untouched. A cooldown prevents chains of
/// near events from pulling an entire passage away from its performed timing.
public final class PlaybackEventAlignment {
    private let window:Int
    private var cooldown = 0
    public init(sampleRate:Double) { window = max(1,Int(sampleRate*0.012)) }
    public func advanceMask(lead:PlaybackAttack,harmony:PlaybackAttack) -> Int {
        if cooldown > 0 { cooldown -= 1; return 0 }
        guard lead.frames == 0 || harmony.frames == 0 else { return 0 }
        func eligible(_ a:PlaybackAttack) -> Bool { a.canAdvance && a.frames > 0 && a.frames <= window && a.spacing > window }
        let mask = (eligible(lead) ? 1 : 0) | (eligible(harmony) ? 2 : 0)
        if mask != 0 { cooldown = window }
        return mask
    }
    public func process(lead:LiveLooper,harmony:HarmonyLoop) {
        let mask = advanceMask(lead:lead.nextPlaybackAttack(),harmony:harmony.nextPlaybackAttack())
        if mask & 1 != 0 { lead.advancePlaybackAttack() }
        if mask & 2 != 0 { harmony.advancePlaybackAttack() }
    }
}
