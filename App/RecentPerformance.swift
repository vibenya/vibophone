import Foundation

/// UI owns the scene history; PCM and rendered events are owned by the
/// audio callback. A fixed window of scene snapshots uses the same sample clock.
@MainActor
final class RecentPerformance {
    private var scenes: [PerformanceSceneEvent] = []
    private var firstScene = 0
    private var cursor: Int64 = -1
    private let maximumScenes = 2_800

    private static let visualRate = 48_000.0
    private var motion = PerformanceMotion(sampleRate: visualRate)

    private var frame: Int64 { Int64(ProcessInfo.processInfo.systemUptime * Self.visualRate) }

    func contact(id: Int, kind: PerformanceTouchEvent.Kind, note: Int, point: SurfacePoint) {
        motion.ingest(.init(frame: frame, id: id, kind: kind, note: note, point: point))
    }

    func marks() -> [PerformanceMotion.Mark] { motion.marks(at: frame) }

    var hasLoopMarks: Bool { loopVisualsRunning && motion.hasMarks(in: 3..<15, at: frame) }
    private var loopVisualsRunning = false

    func sample(_ capture: PerformanceCapture, loopsRunning: Bool, scene: @autoclosure () -> PerformanceScene) {
        loopVisualsRunning = loopsRunning
        guard let update = capture.visualUpdates(since: cursor), update.endFrame > cursor else { return }
        if cursor < update.startFrame {
            // The old scene log and its playheads cannot span a gated gap.
            scenes.removeAll(keepingCapacity: true)
            firstScene = 0
            clearLoopVisuals()
            loopVisualsRunning = loopsRunning
        }
        cursor = update.endFrame
        let uiFrame = frame
        let visualRatio = Self.visualRate / capture.sampleRate
        for event in update.touches where event.id >= 3 {
            let time = uiFrame - Int64(Double(update.endFrame - event.frame) * visualRatio)
            motion.ingest(.init(frame: time, id: event.id, kind: event.kind, note: event.note, point: event.point))
        }
        let newScene = scene()
        if scenes.last?.scene != newScene || scenes.isEmpty {
            // endFrame is exclusive; the newest state belongs to the last
            // completed frame and must be included when saving right now.
            scenes.append(.init(frame: update.endFrame - 1, scene: newScene))
        }
        while firstScene + 1 < scenes.count, scenes[firstScene + 1].frame < update.startFrame {
            firstScene += 1
        }
        if firstScene > 120 || scenes.count > maximumScenes + 120 {
            let discard = max(firstScene, scenes.count - maximumScenes)
            scenes.removeFirst(discard)
            firstScene = 0
        }
    }

    func resetCaptureClock() {
        cursor = -1
        scenes.removeAll(keepingCapacity: true)
        firstScene = 0
        motion = PerformanceMotion(sampleRate: Self.visualRate)
        loopVisualsRunning = false
    }

    func clearLoopVisuals() {
        motion.removeContacts(in: 3..<15, at: frame)
        loopVisualsRunning = false
    }

    func sceneHistory(fallback: @autoclosure () -> PerformanceScene) -> [PerformanceSceneEvent] {
        if scenes.isEmpty {
            return [.init(frame: 0, scene: fallback())]
        }
        return Array(scenes[firstScene...])
    }

    nonisolated static func select(_ capture: PerformanceCapture.Snapshot, scenes: [PerformanceSceneEvent]) -> PerformanceSelection? {
        // Track a single repeating layer to keep coincident phase wraps from
        // several rings from producing a misleading very short suggestion.
        let ranges = (0...4).map { index in
            var last: Double?
            var boundaries: [Int64] = []
            for sample in scenes {
                let current = index == 4 ? sample.scene.harmonyLoop.position
                    : sample.scene.loops.indices.contains(index) ? sample.scene.loops[index].position : nil
                if let current, let last, last > 0.55 && current < 0.4 { boundaries.append(sample.frame) }
                last = current
            }
            return boundaries
        }
        func latestPeriod(_ frames: [Int64]) -> Int64 {
            guard frames.count >= 2, let last = frames.last else { return 0 }
            return last - frames[frames.count - 2]
        }
        let repeated = ranges.max { latestPeriod($0) < latestPeriod($1) } ?? []
        return PerformanceSelection(capture: capture, loopBoundaries: repeated)
    }
}
