import Foundation
import Synchronization

public struct PerformanceTouchEvent: Codable, Equatable, Sendable {
    public enum Kind: Int, Codable, Sendable { case attack, move, release }

    public let frame: Int64
    public let id: Int
    public let kind: Kind
    public let note: Int
    public let point: SurfacePoint

    public init(frame: Int64, id: Int, kind: Kind, note: Int, point: SurfacePoint) {
        self.frame = frame
        self.id = id
        self.kind = kind
        self.note = note
        self.point = point
    }
}

public struct PerformanceChordEvent: Codable, Equatable, Sendable {
    public let frame: Int64
    public let chord: HarmonyChord?

    public init(frame: Int64, chord: HarmonyChord?) {
        self.frame = frame
        self.chord = chord
    }
}

private struct CaptureEvent {
    let frame: Int64
    let word: UInt64
    let point: SurfacePoint

    init(_ touch: PerformanceTouchEvent) {
        frame = touch.frame
        word = UInt64(touch.id) | UInt64(touch.kind.rawValue) << 4 | UInt64(touch.note) << 8
        point = touch.point
    }

    init(_ chord: PerformanceChordEvent) {
        frame = chord.frame
        word = 15 | ((chord.chord?.word ?? 0) << 8)
        point = .init(0, 0)
    }

    init(frame: Int64, word: UInt64, point: SurfacePoint) {
        self.frame = frame
        self.word = word
        self.point = point
    }

    var touch: PerformanceTouchEvent? {
        let id = Int(word & 15)
        guard id < 15, let kind = PerformanceTouchEvent.Kind(rawValue: Int((word >> 4) & 3)) else { return nil }
        return .init(frame: frame, id: id, kind: kind, note: Int(word >> 8), point: point)
    }

    var chord: PerformanceChordEvent {
        let chordWord = word >> 8
        return .init(frame: frame, chord: chordWord == 0 ? nil : HarmonyChord(word: chordWord))
    }
}

// All accesses to a slot, including its stamp, are atomic and sequentially
// consistent. A reader racing reuse can detect the write without locking.
private struct CaptureEventSlot: ~Copyable {
    let stamp = Atomic<Int64>(-1)
    let frame = Atomic<Int64>(0)
    let word = Atomic<UInt64>(0)
    let x = Atomic<UInt64>(0)
    let y = Atomic<UInt64>(0)

    func write(_ event: CaptureEvent?, stamp sequence: Int64) {
        stamp.store(-1, ordering: .sequentiallyConsistent)
        frame.store(event?.frame ?? -1, ordering: .sequentiallyConsistent)
        word.store(event?.word ?? 0, ordering: .sequentiallyConsistent)
        x.store(event?.point.x.bitPattern ?? 0, ordering: .sequentiallyConsistent)
        y.store(event?.point.y.bitPattern ?? 0, ordering: .sequentiallyConsistent)
        stamp.store(sequence, ordering: .sequentiallyConsistent)
    }

    func read(stamp sequence: Int64) -> (valid: Bool, event: CaptureEvent?) {
        guard stamp.load(ordering: .sequentiallyConsistent) == sequence else { return (false, nil) }
        let index = frame.load(ordering: .sequentiallyConsistent)
        let data = word.load(ordering: .sequentiallyConsistent)
        let point = SurfacePoint(Double(bitPattern: x.load(ordering: .sequentiallyConsistent)),
                                 Double(bitPattern: y.load(ordering: .sequentiallyConsistent)))
        guard stamp.load(ordering: .sequentiallyConsistent) == sequence else { return (false, nil) }
        return (true, index < 0 ? nil : CaptureEvent(frame: index, word: data, point: point))
    }
}

private struct CaptureTouchState {
    var attack: PerformanceTouchEvent?
    var latest: PerformanceTouchEvent?
    var revision: UInt64 = 0

    mutating func apply(_ event: PerformanceTouchEvent) {
        switch event.kind {
        case .attack:
            attack = event
            latest = nil
        case .move:
            latest = event
        case .release:
            attack = nil
            latest = nil
        }
    }
}

/// One render writer. Snapshots and incremental readers can run concurrently
/// on other threads. Recording methods must only be called by the render writer.
public final class PerformanceCapture: @unchecked Sendable {
    public struct Snapshot: Sendable {
        public let sampleRate: Double
        public let startFrame: Int64
        public let endFrame: Int64
        /// Native-endian interleaved Float32 stereo.
        public let audio: Data
        /// May begin with actual pre-window events for contacts held at start.
        public let touches: [PerformanceTouchEvent]
        public let chords: [PerformanceChordEvent]
    }

    public struct VisualUpdates: Sendable {
        public let startFrame: Int64
        public let endFrame: Int64
        public let touches: [PerformanceTouchEvent]
        public let chords: [PerformanceChordEvent]
    }

    public let sampleRate: Double
    private let frameCapacity: Int64
    private let audioCapacity: Int64
    private let eventCapacity: Int64
    private let audio: UnsafeMutablePointer<Atomic<UInt64>>
    private let events: UnsafeMutablePointer<CaptureEventSlot>
    private let context: UnsafeMutablePointer<CaptureEventSlot>
    private let publication = Atomic<Int64>(0)
    private let availableStart = Atomic<Int64>(0)
    private let availableEnd = Atomic<Int64>(0)
    private let publishedEventStart = Atomic<Int64>(0)
    private let publishedEventEnd = Atomic<Int64>(0)
    private let contextStamp = Atomic<Int64>(0)
    private let audioWriteEnd = Atomic<Int64>(0)
    private static let touchCount = 15
    private static let contextCount = touchCount * 2 + 1

    // Render-thread state.
    private var frame: Int64 = 0
    private var capturing = false
    private var segmentStart: Int64 = 0
    private var eventStart: Int64 = 0
    private var eventEnd: Int64 = 0
    private var touches = [CaptureTouchState](repeating: CaptureTouchState(), count: touchCount)
    private var precedingTouches = [CaptureTouchState](repeating: CaptureTouchState(), count: touchCount)
    private var chord: PerformanceChordEvent?
    private var precedingChord: PerformanceChordEvent?
    private var contextChanged = true
    private var writtenContextStamp: Int64 = 0
    private var writtenPublication: Int64 = 0

    public init(sampleRate: Double, duration: Double = 90, eventCapacity: Int? = nil) {
        let rate = sampleRate.isFinite ? min(192_000, max(1, sampleRate)) : 48_000
        let seconds = duration.isFinite ? min(90, max(0, duration)) : 90
        self.sampleRate = rate
        frameCapacity = max(1, Int64((rate * seconds).rounded()))
        // One second of slack lets a reader copy the oldest valid frame while
        // the next render buffers are arriving, even when the logical ring is full.
        audioCapacity = frameCapacity + Int64(rate.rounded(.up))
        self.eventCapacity = Int64(min(262_144, max(1, eventCapacity ?? max(512, Int(seconds * 2_000)))))
        audio = .allocate(capacity: Int(audioCapacity))
        events = .allocate(capacity: Int(self.eventCapacity))
        context = .allocate(capacity: Self.contextCount)
        for i in 0..<Int(audioCapacity) { audio.advanced(by: i).initialize(to: Atomic(0)) }
        for i in 0..<Int(self.eventCapacity) { events.advanced(by: i).initialize(to: CaptureEventSlot()) }
        for i in 0..<Self.contextCount { context.advanced(by: i).initialize(to: CaptureEventSlot()) }
    }

    deinit {
        audio.deinitialize(count: Int(audioCapacity))
        audio.deallocate()
        events.deinitialize(count: Int(eventCapacity))
        events.deallocate()
        context.deinitialize(count: Self.contextCount)
        context.deallocate()
    }

    public var publishedEndFrame: Int64 { availableEnd.load(ordering: .acquiring) }

    public func beginBuffer(frameCount: Int, capturing enabled: Bool) {
        if enabled && !capturing {
            segmentStart = frame
            eventStart = eventEnd
            for i in 0..<Self.touchCount { precedingTouches[i] = touches[i] }
            precedingChord = chord
            contextChanged = true
        }
        capturing = enabled
        guard enabled else { return }
        // A reader that sees a replaced sample also sees this earlier write
        // when it validates the watermark after copying.
        audioWriteEnd.store(frame + Int64(frameCount), ordering: .releasing)
    }

    public func recordTouch(id: Int, kind: PerformanceTouchEvent.Kind, note: Int, point: SurfacePoint) {
        guard (0..<Self.touchCount).contains(id), (0...127).contains(note), point.valid else { return }
        let event = PerformanceTouchEvent(frame: frame, id: id, kind: kind, note: note, point: point)
        touches[id].apply(event)
        if capturing { append(CaptureEvent(event)) }
    }

    /// A changed attack revision is a retrigger even if note and position match.
    /// A nil point releases a previously active contact.
    public func updateTouch(id: Int, note: Int, point: SurfacePoint?, attackRevision: UInt64) {
        guard (0..<Self.touchCount).contains(id) else { return }
        let attack = touches[id].attack
        let previous = touches[id].latest ?? attack
        guard let point, point.valid else {
            if let previous { recordTouch(id: id, kind: .release, note: previous.note, point: previous.point) }
            return
        }
        if attack == nil || touches[id].revision != attackRevision {
            touches[id].revision = attackRevision
            recordTouch(id: id, kind: .attack, note: note, point: point)
        } else if let previous, previous.note != note || previous.point != point {
            recordTouch(id: id, kind: .move, note: note, point: point)
        }
    }

    public func recordChord(_ next: HarmonyChord?) {
        guard next != chord?.chord else { return }
        let event = PerformanceChordEvent(frame: frame, chord: next)
        chord = event
        if capturing { append(CaptureEvent(event)) }
    }

    @inline(__always) public func recordSample(left: Float, right: Float) {
        if capturing {
            let word = UInt64(left.bitPattern) | UInt64(right.bitPattern) << 32
            audio.advanced(by: Int(frame % audioCapacity)).pointee.store(word, ordering: .releasing)
        }
        frame += 1
    }

    public func endBuffer() {
        guard capturing else { return }
        let start = max(segmentStart, frame - frameCapacity)
        while eventStart < eventEnd,
              let event = events.advanced(by: Int(eventStart % eventCapacity)).pointee.read(stamp: eventStart).event,
              event.frame < start {
            discardOldest(event)
        }
        writtenPublication += 2
        publication.store(writtenPublication - 1, ordering: .sequentiallyConsistent)
        if contextChanged {
            writtenContextStamp += 1
            for i in 0..<Self.touchCount {
                context.advanced(by: i * 2).pointee.write(precedingTouches[i].attack.map(CaptureEvent.init), stamp: writtenContextStamp)
                context.advanced(by: i * 2 + 1).pointee.write(precedingTouches[i].latest.map(CaptureEvent.init), stamp: writtenContextStamp)
            }
            context.advanced(by: Self.contextCount - 1).pointee.write(precedingChord.map(CaptureEvent.init), stamp: writtenContextStamp)
            contextStamp.store(writtenContextStamp, ordering: .sequentiallyConsistent)
            contextChanged = false
        }
        availableStart.store(start, ordering: .sequentiallyConsistent)
        availableEnd.store(frame, ordering: .sequentiallyConsistent)
        publishedEventStart.store(eventStart, ordering: .sequentiallyConsistent)
        publishedEventEnd.store(eventEnd, ordering: .sequentiallyConsistent)
        publication.store(writtenPublication, ordering: .sequentiallyConsistent)
    }

    private func discardOldest(_ event: CaptureEvent) {
        if let touch = event.touch { precedingTouches[touch.id].apply(touch) }
        else { precedingChord = event.chord }
        contextChanged = true
        eventStart += 1
    }

    private func append(_ event: CaptureEvent) {
        if eventEnd - eventStart == eventCapacity,
           let evicted = events.advanced(by: Int(eventStart % eventCapacity)).pointee.read(stamp: eventStart).event {
            // Shorten the audio window to the first complete frame. Preserve
            // the held state at its edge and never present a partial event frame.
            segmentStart = max(segmentStart, evicted.frame + 1)
            discardOldest(evicted)
        }
        events.advanced(by: Int(eventEnd % eventCapacity)).pointee.write(event, stamp: eventEnd)
        eventEnd += 1
    }

    private struct Window {
        let start: Int64
        let end: Int64
        let firstEvent: Int64
        let nextEvent: Int64
        let contextStamp: Int64
    }

    private func publishedWindow() -> Window? {
        let before = publication.load(ordering: .sequentiallyConsistent)
        guard before > 0, before & 1 == 0 else { return nil }
        let start = availableStart.load(ordering: .sequentiallyConsistent)
        let end = availableEnd.load(ordering: .sequentiallyConsistent)
        let first = publishedEventStart.load(ordering: .sequentiallyConsistent)
        let next = publishedEventEnd.load(ordering: .sequentiallyConsistent)
        let stamp = contextStamp.load(ordering: .sequentiallyConsistent)
        guard start < end, publication.load(ordering: .sequentiallyConsistent) == before else { return nil }
        return Window(start: start, end: end, firstEvent: first, nextEvent: next, contextStamp: stamp)
    }

    private func readVisuals(_ window: Window, since frame: Int64) -> VisualUpdates? {
        var touches: [PerformanceTouchEvent] = []
        var chords: [PerformanceChordEvent] = []
        if frame <= window.start {
            for i in 0..<Self.contextCount {
                let result = context.advanced(by: i).pointee.read(stamp: window.contextStamp)
                guard result.valid else { return nil }
                if let event = result.event {
                    if let touch = event.touch { touches.append(touch) }
                    else { chords.append(event.chord) }
                }
            }
            touches.sort { first, second in
                if first.frame != second.frame { return first.frame < second.frame }
                if first.id != second.id { return first.id < second.id }
                return first.kind.rawValue < second.kind.rawValue
            }
        }
        // Events are chronological. Locate the first new event without
        // rescanning 90 seconds of earlier events on every UI update.
        var first = window.firstEvent
        var end = window.nextEvent
        while first < end {
            let mid = first + (end - first) / 2
            let result = events.advanced(by: Int(mid % eventCapacity)).pointee.read(stamp: mid)
            guard let event = result.event else { return nil }
            if event.frame < frame { first = mid + 1 }
            else { end = mid }
        }
        for i in first..<window.nextEvent {
            let result = events.advanced(by: Int(i % eventCapacity)).pointee.read(stamp: i)
            guard let event = result.event else { return nil }
            if let touch = event.touch { touches.append(touch) }
            else { chords.append(event.chord) }
        }
        return VisualUpdates(startFrame: window.start, endFrame: window.end, touches: touches, chords: chords)
    }

    /// A cursor is the preceding update's endFrame. If it predates startFrame,
    /// consumers must reset and apply the returned held contacts and chord.
    /// Held context is also included when the cursor equals startFrame.
    public func visualUpdates(since frame: Int64) -> VisualUpdates? {
        for _ in 0..<3 {
            guard let window = publishedWindow() else { continue }
            if let visuals = readVisuals(window, since: frame) {
                return visuals
            }
        }
        return nil
    }

    /// Retries if active rendering reused any part of the requested window.
    public func snapshot() -> Snapshot? {
        for _ in 0..<3 {
            guard let window = publishedWindow(),
                  let visuals = readVisuals(window, since: window.start) else { continue }
            var data = Data(count: Int(window.end - window.start) * 8)
            data.withUnsafeMutableBytes { bytes in
                for i in window.start..<window.end {
                    let word = audio.advanced(by: Int(i % audioCapacity)).pointee.load(ordering: .acquiring)
                    bytes.storeBytes(of: word, toByteOffset: Int(i - window.start) * 8, as: UInt64.self)
                }
            }
            guard audioWriteEnd.load(ordering: .acquiring) - audioCapacity <= window.start else { continue }
            return Snapshot(sampleRate: sampleRate, startFrame: window.start, endFrame: window.end,
                            audio: data, touches: visuals.touches, chords: visuals.chords)
        }
        return nil
    }
}
