import AVFoundation
import SwiftUI

@MainActor
final class PerformancePreview: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var errorMessage: String?

    private let take: PerformanceTake
    private let file: AVAudioFile
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var replay: PerformanceReplay
    private var anchor: Int64 = 0
    private var end: Int64 = 0
    private var generation: Int = 0

    init(take: PerformanceTake, url: URL, replay: PerformanceReplayData) throws {
        self.take = take
        file = try AVAudioFile(forReading: url)
        guard file.length == take.endFrame - take.startFrame,
              file.processingFormat.sampleRate == take.sampleRate else { throw PerformanceLibraryError.unavailable }
        self.replay = .init(sampleRate: take.sampleRate, touches: replay.touches,
                            chords: replay.chords, scenes: replay.scenes)
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: file.processingFormat)
        seek(to: Double(take.trimStart - take.startFrame) / take.sampleRate)
    }

    var time: Double { Double(currentFrame) / take.sampleRate }

    private var currentFrame: Int64 {
        guard isPlaying, let rendered = player.lastRenderTime,
              let position = player.playerTime(forNodeTime: rendered) else { return anchor }
        return min(end, anchor + max(0, position.sampleTime))
    }

    func play(from start: Double, through stop: Double) {
        seek(to: start)
        end = localFrame(for: stop)
        guard end > anchor else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { try engine.start() }
            let token = generation
            player.scheduleSegment(file, startingFrame: anchor, frameCount: AVAudioFrameCount(end - anchor),
                                   at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    self.anchor = self.end
                    self.isPlaying = false
                    self.player.stop()
                    self.engine.stop()
                }
            }
            player.play()
            errorMessage = nil
            isPlaying = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func pause() {
        anchor = currentFrame
        generation += 1
        player.stop()
        engine.stop()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        pause()
        anchor = localFrame(for: seconds)
    }

    private func localFrame(for seconds: Double) -> Int64 {
        let duration = Double(file.length) / take.sampleRate
        guard seconds.isFinite else { return 0 }
        return Int64((min(duration, max(0, seconds)) * take.sampleRate).rounded())
    }

    func picture() -> PerformanceReplay.Frame? {
        replay.frame(at: take.startFrame + min(file.length - 1, currentFrame))
    }
}

struct PerformancePreviewCanvas: View {
    @ObservedObject var preview: PerformancePreview

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !preview.isPlaying)) { _ in
            let frame = preview.picture()
            Canvas { context, size in
                guard let frame else { return }
                context.withCGContext {
                    PerformanceRenderer.drawScene(scene: frame.scene, chord: frame.chord, marks: frame.marks,
                                                in: $0, bounds: CGRect(origin: .zero, size: size))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
