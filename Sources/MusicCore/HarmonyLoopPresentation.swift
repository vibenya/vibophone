import Foundation

/// UI-thread value snapshot. Event angles express performed time rather than
/// chord-wheel positions. The outer playhead and inner events share phase zero
/// at twelve o'clock, moving clockwise; no events means an empty orbit.
public struct HarmonyLoopPresentation: Equatable, Sendable {
    public let events: [HarmonyEvent]
    public let timelineDuration: Double
    public let position: Double
    public let recording: Bool
    public let armed: Bool
    public let playing: Bool
    /// Audio-confirmed event, which can precede its recorded angle by the
    /// bounded ensemble alignment window. The clock and event times stay exact.
    public let activeEventIndex: Int?
    public let awaitingStart: Bool

    public init(events: [HarmonyEvent], timelineDuration: Double, position: Double,
                recording: Bool, armed: Bool, playing: Bool, activeEventIndex: Int? = nil, awaitingStart: Bool = false) {
        self.events = events
        self.timelineDuration = timelineDuration.isFinite ? max(0,timelineDuration) : 0
        self.position = position.isFinite ? min(1,max(0,position)) : 0
        self.recording = recording; self.armed = armed; self.playing = playing
        self.awaitingStart = awaitingStart
        self.activeEventIndex = activeEventIndex.flatMap { events.indices.contains($0) ? $0 : nil }
    }
    /// The next actual chord change, including the wrap from the end to the
    /// first event. An unfinished recording cannot predict a future gesture.
    public var nextEventIndex: Int? {
        guard !recording, timelineDuration > 0, !events.isEmpty else { return nil }
        let time = position*timelineDuration
        func changesChord(_ index: Int) -> Bool {
            let previous = index == 0 ? events.count-1 : index-1
            return events[index].chord != events[previous].chord
        }
        if awaitingStart { return events.indices.first(where: changesChord) }
        if playing, let activeEventIndex {
            for offset in 1...events.count {
                let index = (activeEventIndex+offset)%events.count
                if changesChord(index) { return index }
            }
            return nil
        }
        return events.indices.first(where: { events[$0].time > time && changesChord($0) })
            ?? events.indices.first(where: changesChord)
    }
    public func phase(of event: HarmonyEvent) -> Double {
        guard timelineDuration > 0, event.time.isFinite else { return 0 }
        return min(1,max(0,event.time/timelineDuration))
    }
}
