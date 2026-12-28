import Foundation
import Synchronization

public struct LoopPlaybackTouch: Equatable, Sendable {
    public let point: SurfacePoint
    public let note: Int
    public let revision: UInt64
    public let active: Bool
}

/// Fixed, single-audio-writer mailbox. Coordinates, gate and attack revision
/// travel in one atomic word; UI never reads a playing or swapping event bank.
final class LoopTouchMailbox {
    private let value = Atomic<UInt64>(0)
    private var lastWord:UInt64 = 0, lastPoint:SurfacePoint?
    private var revision:UInt64 = 0
    @discardableResult func clear() -> Bool {
        let changed = lastPoint != nil
        if changed { value.store(0,ordering:.releasing) }
        lastPoint = nil; lastWord = 0
        return changed
    }
    @discardableResult func publish(word:UInt64,point:SurfacePoint?,restart:Bool) -> Bool {
        guard let point,point.valid else { return clear() }
        guard restart || word != lastWord || point != lastPoint else { return false }
        if word&128 != 0 && (restart || lastPoint == nil || lastWord&128 == 0 || word>>16 != lastWord>>16) {
            revision = (revision+1)&0xFFFFFF
            if revision == 0 { revision = 1 }
        }
        guard revision > 0 else { return false }
        let x = UInt64((point.x*65535).rounded()), y = UInt64((point.y*65535).rounded())
        let packed = x | (y<<16) | ((word&127)<<32) | (word&128 != 0 ? UInt64(1)<<39 : 0) | (revision<<40)
        value.store(packed,ordering:.releasing); lastWord = word; lastPoint = point
        return true
    }
    var renderedRevision: UInt64 { revision }
    func load() -> LoopPlaybackTouch? {
        let v = value.load(ordering:.acquiring)
        guard v != 0 else { return nil }
        return .init(point:.init(Double(v&65535)/65535,Double((v>>16)&65535)/65535),note:Int((v>>32)&127),revision:v>>40,active:v&(1<<39) != 0)
    }
}
