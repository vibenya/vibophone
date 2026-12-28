import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation

/// A forward cursor over the saved performance. A backward seek reconstructs
/// the same touch state by feeding its history into the live state machine.
struct PerformanceReplay: Sendable {
    struct Frame: Sendable {
        let scene: PerformanceScene
        let chord: HarmonyChord?
        let marks: [PerformanceMotion.Mark]
    }

    private let sampleRate: Double
    private let touches: [PerformanceTouchEvent]
    private let chords: [PerformanceChordEvent]
    private let scenes: [PerformanceSceneEvent]
    private var touchIndex = 0
    private var chordIndex = 0
    private var sceneIndex = 0
    private var scene: PerformanceScene?
    private var chord: HarmonyChord?
    private var currentFrame: Int64?
    private var motion: PerformanceMotion

    init(sampleRate: Double, touches: [PerformanceTouchEvent], chords: [PerformanceChordEvent],
         scenes: [PerformanceSceneEvent]) {
        self.sampleRate = sampleRate
        self.touches = touches.sorted { $0.frame < $1.frame }
        self.chords = chords.sorted { $0.frame < $1.frame }
        self.scenes = scenes.sorted { $0.frame < $1.frame }
        self.motion = PerformanceMotion(sampleRate: sampleRate)
    }

    mutating func frame(at absoluteFrame: Int64) -> Frame? {
        if let currentFrame, absoluteFrame < currentFrame {
            touchIndex = 0
            chordIndex = 0
            sceneIndex = 0
            scene = nil
            chord = nil
            motion = PerformanceMotion(sampleRate: sampleRate)
        }
        currentFrame = absoluteFrame
        while touchIndex < touches.count, touches[touchIndex].frame <= absoluteFrame {
            motion.ingest(touches[touchIndex])
            touchIndex += 1
        }
        while sceneIndex < scenes.count, scenes[sceneIndex].frame <= absoluteFrame {
            scene = scenes[sceneIndex].scene
            sceneIndex += 1
        }
        while chordIndex < chords.count, chords[chordIndex].frame <= absoluteFrame {
            chord = chords[chordIndex].chord
            chordIndex += 1
        }
        let marks = motion.marks(at: absoluteFrame)
        guard let scene = scene ?? scenes.first?.scene else { return nil }
        return Frame(scene: scene, chord: chordIndex > 0 ? chord : scene.chord, marks: marks)
    }
}

enum PerformanceVideoExporter {
    private enum Failure: LocalizedError {
        case invalidRange, unsupportedAudio, incompleteAudio, videoBuffer, writer, stalled

        var errorDescription: String? {
            switch self {
            case .invalidRange: return "The chosen time range is outside the recording."
            case .unsupportedAudio: return "The recording has an unsupported audio format."
            case .incompleteAudio: return "The recording ended before the chosen range."
            case .videoBuffer: return "The video frame could not be rendered."
            case .writer: return "The video could not be written."
            case .stalled: return "The video encoder stopped accepting data."
            }
        }
    }

    static func export(audioURL: URL, sampleRate: Double, startFrame: Int64, range: Range<Int64>,
                       touches: [PerformanceTouchEvent], chords: [PerformanceChordEvent],
                       scenes: [PerformanceSceneEvent],
                       progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let task = Task.detached(priority: .userInitiated) {
            try await write(audioURL: audioURL, sampleRate: sampleRate, startFrame: startFrame, range: range,
                            touches: touches, chords: chords, scenes: scenes, progress: progress)
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private static func write(audioURL: URL, sampleRate: Double, startFrame: Int64, range: Range<Int64>,
                              touches: [PerformanceTouchEvent], chords: [PerformanceChordEvent],
                              scenes: [PerformanceSceneEvent], progress: @Sendable (Double) -> Void) async throws -> URL {
        try Task.checkCancellation()
        guard !range.isEmpty, range.lowerBound >= startFrame, !scenes.isEmpty else { throw Failure.invalidRange }
        guard sampleRate.isFinite, sampleRate > 0, sampleRate <= Double(Int32.max),
              sampleRate.rounded() == sampleRate else { throw Failure.unsupportedAudio }
        let rate = Int32(sampleRate)
        let file = try AVAudioFile(forReading: audioURL, commonFormat: .pcmFormatFloat32, interleaved: true)
        let format = file.processingFormat
        guard format.sampleRate == sampleRate, format.channelCount == 2 else { throw Failure.unsupportedAudio }
        let relativeStart = range.lowerBound - startFrame
        let frameCount = range.upperBound - range.lowerBound
        guard relativeStart <= file.length, frameCount <= file.length - relativeStart else { throw Failure.incompleteAudio }
        file.framePosition = relativeStart

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("Vibophone-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        var succeeded = false
        defer {
            if !succeeded {
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: outputURL)
            }
        }
        writer.shouldOptimizeForNetworkUse = true
        writer.movieTimeScale = rate

        let width = 720
        let height = 1280
        let framesPerSecond: Int32 = 30
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 4_500_000,
                AVVideoExpectedSourceFrameRateKey: framesPerSecond,
                AVVideoMaxKeyFrameIntervalKey: framesPerSecond * 2
            ]
        ])
        video.mediaTimeScale = rate
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000
        ], sourceFormatHint: format.formatDescription)
        guard writer.canAdd(video), writer.canAdd(audio) else { throw Failure.writer }
        writer.add(video)
        writer.add(audio)
        guard writer.startWriting() else { throw writer.error ?? Failure.writer }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2_048) else { throw Failure.videoBuffer }

        let sceneAtStart = scenes.filter { $0.frame <= range.lowerBound }.max { $0.frame < $1.frame }
            ?? scenes.min { $0.frame < $1.frame }
        let rawTouches = touches.sorted { $0.frame < $1.frame }
        let stableTouches = PerformanceMotion.stabilized(rawTouches, sampleRate: sampleRate,
                                                         surfaceAspect: sceneAtStart?.scene.surfaceAspect ?? 0.6)
        let stableScenes = stabilizedMemory(scenes, original: rawTouches, stabilized: stableTouches)
        var replay = PerformanceReplay(sampleRate: sampleRate, touches: stableTouches, chords: chords, scenes: stableScenes)
        var audioFrame: Int64 = 0
        var videoFrame: Int64 = 0
        var nextVideoOffset: Int64 = 0
        var lastAdvance = ContinuousClock.now
        var lastProgress = 0.0
        progress(0)

        while audioFrame < frameCount || nextVideoOffset < frameCount {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw writer.error ?? Failure.writer }

            // Feed the earlier stream first, with independent backpressure.
            // Either writer input can drain while the other is waiting.
            let canWriteVideo = nextVideoOffset < frameCount && video.isReadyForMoreMediaData
            let canWriteAudio = audioFrame < frameCount && audio.isReadyForMoreMediaData
            if canWriteVideo && (!canWriteAudio || nextVideoOffset <= audioFrame) {
                let time = CMTime(value: videoFrame, timescale: framesPerSecond)
                let frame = replay.frame(at: range.lowerBound + nextVideoOffset)
                try autoreleasepool {
                    let image = try render(frame, pool: pool, width: width, height: height)
                    guard adaptor.append(image, withPresentationTime: time) else { throw writer.error ?? Failure.writer }
                }
                videoFrame += 1
                nextVideoOffset = videoFrame * Int64(rate) / Int64(framesPerSecond)
                if nextVideoOffset >= frameCount { video.markAsFinished() }
                lastAdvance = .now
            } else if canWriteAudio {
                let count = AVAudioFrameCount(min(Int64(pcm.frameCapacity), frameCount - audioFrame))
                try autoreleasepool {
                    try file.read(into: pcm, frameCount: count)
                    guard pcm.frameLength == count else { throw Failure.incompleteAudio }
                    let sample = try audioSample(pcm, start: audioFrame, rate: rate)
                    guard audio.append(sample) else { throw writer.error ?? Failure.writer }
                }
                audioFrame += Int64(count)
                if audioFrame >= frameCount { audio.markAsFinished() }
                lastAdvance = .now
            } else {
                guard ContinuousClock.now - lastAdvance < .seconds(20) else { throw Failure.stalled }
                try await Task.sleep(for: .milliseconds(3))
            }
            let fraction = min(0.98, Double(min(audioFrame, nextVideoOffset)) / Double(frameCount))
            if fraction >= lastProgress + 0.01 {
                lastProgress = fraction
                progress(fraction)
            }
        }
        writer.endSession(atSourceTime: CMTime(value: frameCount, timescale: rate))
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? Failure.writer }
        succeeded = true
        progress(1)
        return outputURL
    }

    private static func audioSample(_ pcm: AVAudioPCMBuffer, start: Int64, rate: Int32) throws -> CMSampleBuffer {
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: rate),
                                        presentationTimeStamp: CMTime(value: start, timescale: rate),
                                        decodeTimeStamp: .invalid)
        var size = Int(pcm.format.streamDescription.pointee.mBytesPerFrame)
        let status = CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
                                          makeDataReadyCallback: nil, refcon: nil,
                                          formatDescription: pcm.format.formatDescription,
                                          sampleCount: Int(pcm.frameLength), sampleTimingEntryCount: 1,
                                          sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size,
                                          sampleBufferOut: &sample)
        guard status == noErr, let sample,
              CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: kCFAllocatorDefault,
                                                            blockBufferMemoryAllocator: kCFAllocatorDefault,
                                                            flags: 0, bufferList: pcm.audioBufferList) == noErr,
              CMSampleBufferSetDataReady(sample) == noErr else { throw Failure.unsupportedAudio }
        return sample
    }

    /// A memory ring shares geometry with its attack. Move the display-only
    /// copy by the same displacement, so the ring keeps its visual continuity
    /// and small slide corrections remain visible in the exported frames.
    private static func stabilizedMemory(_ scenes: [PerformanceSceneEvent], original: [PerformanceTouchEvent],
                                         stabilized: [PerformanceTouchEvent]) -> [PerformanceSceneEvent] {
        struct Adjustment {
            let point: SurfacePoint
            let offset: SurfacePoint
        }
        var active: [Int: Adjustment] = [:]
        var remembered: [Int: [Adjustment]] = [:]
        var nextTouch = 0
        return scenes.sorted { $0.frame < $1.frame }.map { entry in
            while nextTouch < original.count, original[nextTouch].frame <= entry.frame {
                let raw = original[nextTouch]
                if (0..<3).contains(raw.id) {
                    let adjusted = stabilized[nextTouch].point
                    let adjustment = Adjustment(point: raw.point,
                                                offset: .init(adjusted.x - raw.point.x, adjusted.y - raw.point.y))
                    if raw.kind == .release {
                        remembered[raw.id, default: []].append(adjustment)
                        if remembered[raw.id, default: []].count > 12 { remembered[raw.id]?.removeFirst() }
                        active.removeValue(forKey: raw.id)
                    } else {
                        active[raw.id] = adjustment
                    }
                }
                nextTouch += 1
            }
            let scene = entry.scene
            let memory = scene.memory.map { note in
                guard let id = note.contactID else { return note }
                let aspect = max(0.1, scene.surfaceAspect)
                func distance(_ candidate: Adjustment) -> Double {
                    hypot(note.point.x - candidate.point.x, (note.point.y - candidate.point.y) / aspect)
                }
                let allowance = note.radius + 1.0 / 390
                let adjustment = active[id].flatMap { distance($0) <= allowance ? $0 : nil }
                    ?? remembered[id]?.last { distance($0) <= allowance }
                guard let adjustment else { return note }
                let point = SurfacePoint(note.point.x + adjustment.offset.x, note.point.y + adjustment.offset.y)
                return PerformanceScene.Memory(point: point, note: note.note, opacity: note.opacity,
                                               radius: note.radius, contactID: note.contactID)
            }
            let updated = PerformanceScene(isHarmony: scene.isHarmony, chord: scene.chord, choices: scene.choices,
                                           accent: scene.accent, memory: memory, loops: scene.loops,
                                           harmonyLoop: scene.harmonyLoop, surfaceAspect: scene.surfaceAspect,
                                           visibleHeight: scene.visibleHeight, contactRadius: scene.contactRadius ?? 28.0 / 390,
                                           selectedRegister: scene.selectedRegister, upperOctave: scene.upperOctave)
            return .init(frame: entry.frame, scene: updated)
        }
    }

    private static func render(_ frame: PerformanceReplay.Frame?, pool: CVPixelBufferPool,
                               width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
              let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw Failure.videoBuffer }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { throw Failure.videoBuffer }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if let frame {
            PerformanceRenderer.drawScene(scene: frame.scene, chord: frame.chord, marks: frame.marks,
                                        in: context, bounds: bounds)
        } else {
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(bounds)
        }
        return buffer
    }
}
