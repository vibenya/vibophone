import Foundation

/// A tick always means exact musical time. A badge is a legible chord symbol;
/// its leader makes any displacement from the tick explicit.
public struct HarmonyEventMarker: Equatable, Sendable {
    public let eventIndex: Int
    public let anchorPhase: Double
    public let badgePhase: Double
}

public enum HarmonyEventLayout {
    /// Spreads only crowded badges, preserving event order and every true phase.
    /// Isotonic projection finds the smallest squared displacement on an unwrapped
    /// circle cut at its largest empty gap. No audio time is modified.
    public static func markers(events:[HarmonyEvent],duration:Double,minimumSeparation:Double = 0.10) -> [HarmonyEventMarker] {
        guard duration.isFinite, duration > 0 else { return [] }
        let ordered = events.enumerated().compactMap { index,event -> (Int,Double)? in
            guard event.time.isFinite, event.time >= 0, event.time < duration else { return nil }
            return (index,event.time/duration)
        }.sorted { $0.1 < $1.1 }
        guard !ordered.isEmpty else { return [] }
        guard ordered.count > 1 else { return [.init(eventIndex:ordered[0].0,anchorPhase:ordered[0].1,badgePhase:ordered[0].1)] }
        let count = ordered.count
        let separation = min(max(0,minimumSeparation.isFinite ? minimumSeparation : 0.10),1/Double(count))
        var cut = 0, largestGap = -1.0
        for index in ordered.indices {
            let next = (index+1)%count
            let gap = ordered[next].1 + (next == 0 ? 1 : 0) - ordered[index].1
            if gap > largestGap { largestGap = gap; cut = next }
        }
        let rotated = (0..<count).map { ordered[($0+cut)%count] }
        let anchors = rotated.map { $0.1 < rotated[0].1 ? $0.1+1 : $0.1 }
        struct Pool { var sum:Double; var count:Int; var mean:Double { sum/Double(count) } }
        var pools:[Pool] = []
        for index in 0..<count {
            pools.append(.init(sum:anchors[index]-Double(index)*separation,count:1))
            while pools.count > 1, pools[pools.count-2].mean > pools[pools.count-1].mean {
                let right = pools.removeLast(), left = pools.removeLast()
                pools.append(.init(sum:left.sum+right.sum,count:left.count+right.count))
            }
        }
        var badges:[Double] = []
        for pool in pools {
            for _ in 0..<pool.count { badges.append(pool.mean+Double(badges.count)*separation) }
        }
        // At very high density the circle itself is the constraint. A uniform
        // ordered fan is clearer than overprinting circles, and ticks stay true.
        if badges[count-1]-badges[0] > 1-separation+1e-12 {
            let center = anchors.reduce(0,+)/Double(count)
            badges = (0..<count).map { center+(Double($0)-Double(count-1)/2)/Double(count) }
        }
        return (0..<count).map { index in
            let phase = badges[index]-floor(badges[index])
            return .init(eventIndex:rotated[index].0,anchorPhase:rotated[index].1,badgePhase:phase)
        }.sorted { $0.eventIndex < $1.eventIndex }
    }
}
