import Foundation

/// The same sample-clock visual state for live playing and recorded playback.
public struct PerformanceMotion: Sendable {
    public struct Mark: Sendable {
        public enum Kind: Equatable, Sendable { case head, trail }

        public let kind: Kind
        public let id: Int
        public let point: SurfacePoint
        public let note: Int
        public let seed: UInt64
        public let age: Double
        public let opacity: Double
        public let held: Bool
    }

    private struct Head: Sendable {
        let id: Int
        var point: SurfacePoint
        var note: Int
        var attack: Int64
        var trailOrigin: SurfacePoint
        var release: Int64?
        var seed: UInt64
    }

    private struct Trail: Sendable {
        let id: Int
        let point: SurfacePoint
        let note: Int
        let frame: Int64
        let seed: UInt64
    }

    private static let releaseLifetime = 0.64
    private static let trailLifetime = 0.25
    private static let trailSpacing = 0.021
    private let sampleRate: Double
    private var heads: [Int: Head] = [:]
    private var released: [Head] = []
    private var trail: [Trail] = []
    private var nextSeed: UInt64 = 0

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : 48_000
    }

    /// Events are ordered by capture time within each contact, with ties kept in
    /// capture order. Contact IDs can be reused once a contact is released.
    public mutating func ingest(_ event: PerformanceTouchEvent) {
        guard event.point.x.isFinite, event.point.y.isFinite else { return }
        switch event.kind {
        case .attack:
            if var head = heads[event.id] {
                head.release = event.frame
                released.append(head)
            }
            heads[event.id] = Head(id: event.id, point: event.point, note: event.note, attack: event.frame,
                                   trailOrigin: event.point, release: nil, seed: makeSeed())
        case .move, .release:
            guard var head = heads[event.id] else { return }
            let distance = hypot(event.point.x - head.trailOrigin.x, event.point.y - head.trailOrigin.y)
            if distance >= Self.trailSpacing {
                let count = Int(min(5, distance / Self.trailSpacing))
                for index in 0..<count {
                    let point = Self.mix(head.trailOrigin, event.point, fraction: Double(index) / Double(count))
                    trail.append(Trail(id: event.id, point: point, note: head.note, frame: event.frame, seed: makeSeed()))
                }
                head.trailOrigin = event.point
            }
            head.point = event.point
            if head.note != event.note {
                head.note = event.note
                head.attack = event.frame
            }
            if event.kind == .release {
                heads.removeValue(forKey: event.id)
                head.release = event.frame
                released.append(head)
            } else {
                heads[event.id] = head
            }
        }
        if trail.count > 80 { trail.removeFirst(trail.count - 80) }
        if released.count > 24 { released.removeFirst(released.count - 24) }
    }

    public mutating func removeContacts(in ids: Range<Int>, at frame: Int64) {
        for id in ids {
            guard let head = heads[id] else { continue }
            ingest(PerformanceTouchEvent(frame: max(frame, head.attack), id: id, kind: .release,
                                         note: head.note, point: head.point))
        }
    }

    public func hasMarks(in ids: Range<Int>, at frame: Int64) -> Bool {
        heads.values.contains { ids.contains($0.id) && $0.attack <= frame }
            || released.contains {
                guard ids.contains($0.id), let release = $0.release else { return false }
                return Double(frame - release) < Self.releaseLifetime * sampleRate
            }
    }

    /// Time advances even after the last touch, allowing releases to fade.
    public mutating func marks(at frame: Int64) -> [Mark] {
        let rate = sampleRate
        trail.removeAll { Double(frame - $0.frame) >= Self.trailLifetime * rate }
        released.removeAll { Double(frame - ($0.release ?? frame)) >= Self.releaseLifetime * rate }
        var marks = trail.compactMap { sample -> Mark? in
            guard sample.frame <= frame else { return nil }
            let age = seconds(from: sample.frame, to: frame)
            return Mark(kind: .trail, id: sample.id, point: sample.point, note: sample.note, seed: sample.seed,
                        age: age, opacity: 0.31 * pow(1 - age / Self.trailLifetime, 1.45), held: false)
        }
        for head in released + heads.values.sorted(by: { $0.seed < $1.seed }) {
            guard head.attack <= frame else { continue }
            let held = head.release.map { $0 > frame } ?? true
            let age = seconds(from: head.attack, to: frame)
            let fade = head.release.map { min(1, seconds(from: $0, to: frame) / Self.releaseLifetime) } ?? 0
            marks.append(Mark(kind: .head, id: head.id, point: head.point, note: head.note, seed: head.seed,
                              age: age, opacity: pow(1 - fade, 1.75), held: held))
        }
        return marks
    }

    /// Stabilize repeated attacks and soften small lateral slide jitter for
    /// portrait export. Contact IDs, event kinds and sample times are preserved.
    public static func stabilized(_ events: [PerformanceTouchEvent], sampleRate: Double,
                                  surfaceAspect: Double) -> [PerformanceTouchEvent] {
        struct Anchor {
            let note: Int
            let point: SurfacePoint
            var frame: Int64
            var contact: Int?
        }
        let aspect = surfaceAspect.isFinite && surfaceAspect > 0 ? surfaceAspect : 0.6
        let rate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : 48_000
        let retention = rate * 5
        var anchors: [Anchor] = []
        var offsets: [Int: SurfacePoint] = [:]
        func distance(_ a: SurfacePoint, _ b: SurfacePoint) -> Double {
            hypot(a.x - b.x, (a.y - b.y) / aspect)
        }
        let translated = events.map { event in
            guard event.point.valid else { return event }
            switch event.kind {
            case .attack:
                for index in anchors.indices where anchors[index].contact == event.id {
                    anchors[index].contact = nil
                }
                anchors.removeAll { $0.contact == nil && Double(event.frame - $0.frame) > retention }
                let neighbors = anchors.indices.filter {
                    anchors[$0].note == event.note && distance(anchors[$0].point, event.point) < 0.055
                }
                let nearActive = neighbors.contains { anchors[$0].contact != nil }
                if !nearActive,
                   let index = neighbors.min(by: {
                       distance(anchors[$0].point, event.point) < distance(anchors[$1].point, event.point)
                   }) {
                    let target = mix(event.point, anchors[index].point, fraction: 0.9)
                    offsets[event.id] = SurfacePoint(target.x - event.point.x, target.y - event.point.y)
                    anchors[index].frame = event.frame
                    anchors[index].contact = event.id
                } else {
                    anchors.append(Anchor(note: event.note, point: event.point, frame: event.frame, contact: event.id))
                    offsets[event.id] = nil
                }
            case .move, .release:
                break
            }
            let offset = offsets[event.id] ?? SurfacePoint(0, 0)
            if event.kind == .release {
                offsets[event.id] = nil
                for index in anchors.indices where anchors[index].contact == event.id {
                    anchors[index].contact = nil
                    anchors[index].frame = event.frame
                }
            }
            // Keep the same translation even at the field edge. The renderer clips it.
            return PerformanceTouchEvent(frame: event.frame, id: event.id, kind: event.kind,
                                         note: event.note, point: .init(event.point.x + offset.x, event.point.y + offset.y))
        }
        return smoothSlides(translated, sampleRate: rate, aspect: aspect)
    }

    private static func smoothSlides(_ events: [PerformanceTouchEvent], sampleRate: Double,
                                     aspect: Double) -> [PerformanceTouchEvent] {
        var recent: [Int: (previous: Int?, current: Int)] = [:]
        var result = events
        for (index, next) in events.enumerated() {
            if next.kind == .attack {
                recent[next.id] = (nil, index)
                continue
            }
            guard let contact = recent[next.id] else { continue }
            recent[next.id] = next.kind == .release ? nil : (contact.current, index)
            guard let previousIndex = contact.previous else { continue }
            let previous = events[previousIndex]
            let current = events[contact.current]
            guard current.kind == .move, current.note == previous.note,
                  previous.frame < current.frame, current.frame < next.frame,
                  Double(next.frame - previous.frame) <= sampleRate * 0.12 else { continue }

            // Remove only the small perpendicular wobble. Projection along
            // the segment stays intact, including unequally spaced samples.
            let span = SurfacePoint(next.point.x - previous.point.x,
                                    (next.point.y - previous.point.y) / aspect)
            let length = hypot(span.x, span.y)
            guard length.isFinite, length > 0 else { continue }
            let tangent = SurfacePoint(span.x / length, span.y / length)
            let displacement = SurfacePoint(current.point.x - previous.point.x,
                                            (current.point.y - previous.point.y) / aspect)
            let outgoing = SurfacePoint(span.x - displacement.x, span.y - displacement.y)
            let dot = displacement.x * outgoing.x + displacement.y * outgoing.y
            let speedProduct = hypot(displacement.x, displacement.y) * hypot(outgoing.x, outgoing.y)
            guard dot > 0.65 * speedProduct else { continue }
            let along = displacement.x * tangent.x + displacement.y * tangent.y
            let sideways = displacement.x * -tangent.y + displacement.y * tangent.x
            let magnitude = abs(sideways)
            let tolerance = 0.022
            guard along > 0, along < length, magnitude > 1e-9, magnitude < tolerance else { continue }

            // Fade out the correction as lateral displacement approaches an
            // intended corner. Endpoints and pitch changes always stay fixed.
            let correction = sideways * 0.75 * (1 - pow(magnitude / tolerance, 2))
            let point = SurfacePoint(current.point.x + correction * tangent.y,
                                     current.point.y - correction * tangent.x * aspect)
            result[contact.current] = PerformanceTouchEvent(frame: current.frame, id: current.id,
                                                            kind: current.kind, note: current.note, point: point)
        }
        return result
    }

    private mutating func makeSeed() -> UInt64 {
        nextSeed &+= 1
        return nextSeed
    }

    private func seconds(from start: Int64, to end: Int64) -> Double {
        Double(max(0, end - start)) / sampleRate
    }

    private static func mix(_ start: SurfacePoint, _ end: SurfacePoint, fraction: Double) -> SurfacePoint {
        SurfacePoint(start.x + (end.x - start.x) * fraction, start.y + (end.y - start.y) * fraction)
    }
}
