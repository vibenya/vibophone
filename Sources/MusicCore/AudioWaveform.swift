import Synchronization

/// An immutable audio-derived peak envelope, suitable for a circular waveform.
/// Each bin covers `framesPerBin` frames except the final, possibly partial bin.
/// The elapsed recording is always the whole range 0...1; its duration need not
/// be known in advance. Quiet bins retain their place in the performed timeline.
public struct AudioWaveformSnapshot: Equatable, Sendable {
    public let peaks: [Float]
    public let recordedFrames: Int
    public let framesPerBin: Int

    public func normalizedRange(forBin index: Int) -> ClosedRange<Double>? {
        guard peaks.indices.contains(index), recordedFrames > 0 else { return nil }
        let start = Double(index) * Double(framesPerBin)
        let end = min(Double(recordedFrames), start + Double(framesPerBin))
        return start / Double(recordedFrames) ... end / Double(recordedFrames)
    }
}

/// Single-producer streaming waveform with bounded, preallocated storage.
///
/// `append`, `reset` and `publish` belong exclusively to the render thread while
/// the engine is running. They do not allocate or lock. Feed live captured audio
/// (before mixing loop playback) once per stereo frame. Call `publish` at hardware
/// buffer boundaries and at commit/reset, never once per sample. `snapshot` is
/// for UI/background readers and allocates its immutable result there.
///
/// When the timeline fills, adjacent bins are combined by their peak and bin
/// duration doubles. Thus early transients, intervening silence and new audio
/// remain in chronological order without imposing any musical loop duration.
///
/// Publication uses atomic scalars and a sequentially consistent sequence guard.
/// Unlike a seqlock over ordinary memory, even unsuccessful reads have no data
/// race. Readers retry a bounded number of times and may retain their previous
/// UI snapshot when nil is returned. The producer never waits for readers.
public final class AudioWaveform: @unchecked Sendable {
    private final class PublishedPeak {
        let bits = Atomic<UInt32>(0)
    }

    public let capacity: Int
    private let initialWidth: Int
    private let peaks: UnsafeMutablePointer<Float>
    private var frameCount = 0
    private var width: Int
    private let publishedPeaks: [PublishedPeak]
    private let publishedFrames = Atomic<Int>(0)
    private let publishedWidth: Atomic<Int>
    private let sequence = Atomic<UInt64>(0)
    private var producerSequence: UInt64 = 0

    public init(capacity: Int = 128, initialFramesPerBin: Int = 64) {
        // Pair compaction needs an even capacity. Hard bounds keep publication
        // work bounded even when a caller supplies an unsuitable value.
        self.capacity = max(2, min(2_048, capacity)) & ~1
        initialWidth = max(1, min(1_048_576, initialFramesPerBin))
        width = initialWidth
        publishedWidth = Atomic(initialWidth)
        peaks = .allocate(capacity: self.capacity)
        peaks.initialize(repeating: 0, count: self.capacity)
        publishedPeaks = (0..<self.capacity).map { _ in PublishedPeak() }
    }

    deinit { peaks.deallocate() }

    /// Producer-only metadata. Read exclusively on the render owner while the
    /// engine runs; concurrent UI readers must use snapshot instead.
    public var currentRecordedFrames: Int { frameCount }
    public var currentFramesPerBin: Int { width }

    /// Removes samples rendered after the performed release timestamp.
    ///
    /// The render owner computes `lastBinPeak` from retained stereo PCM frames
    /// `(newCount - 1) / currentFramesPerBin * currentFramesPerBin ..< newCount`.
    /// Only that final retained bin needs rescanning, never the full recording.
    /// Earlier bins stay intact and discarded bins are cleared in bounded work.
    /// This method allocates nothing, does not read PCM, and does not publish.
    /// Enlargement/negative counts fail unchanged; an unchanged count is a no-op.
    /// Empty truncation resets storage and bin width for a fresh capture.
    @discardableResult
    public func truncate(toRecordedFrames newCount: Int, lastBinPeak: Float) -> Bool {
        guard newCount >= 0, newCount <= frameCount else { return false }
        guard newCount != frameCount else { return true }
        guard newCount > 0 else { reset(); return true }
        let lastIndex = (newCount - 1) / width
        peaks[lastIndex] = lastBinPeak.isFinite ? max(0, lastBinPeak) : 0
        for index in (lastIndex + 1)..<capacity { peaks[index] = 0 }
        frameCount = newCount
        return true
    }

    /// Clears producer storage. Call publish to make the empty state visible.
    public func reset() {
        frameCount = 0
        width = initialWidth
        for index in 0..<capacity { peaks[index] = 0 }
    }

    /// Commits scratch capture into a stable slot object without swapping any
    /// reference visible to readers. Both producers must belong to this thread;
    /// readers may concurrently access either object's published snapshot.
    /// Equal capacities are required; a mismatch leaves this recording intact.
    /// Call publish afterward to make the committed waveform visible.
    @discardableResult
    public func copyCapture(from source: AudioWaveform) -> Bool {
        guard capacity == source.capacity else { return false }
        frameCount = source.frameCount
        width = source.width
        for index in 0..<capacity { peaks[index] = source.peaks[index] }
        return true
    }

    public func append(left: Float, right: Float) {
        // Prevent integer overflow even for recordings vastly longer than any
        // practical audio buffer; no real capture can approach this guard.
        guard frameCount < Int.max / 2 else { return }
        var index = frameCount / width
        if index == capacity {
            for bin in 0..<(capacity / 2) {
                peaks[bin] = max(peaks[bin * 2], peaks[bin * 2 + 1])
            }
            for bin in (capacity / 2)..<capacity { peaks[bin] = 0 }
            width *= 2
            index = frameCount / width
        }
        let leftPeak = left.isFinite ? abs(left) : 0
        let rightPeak = right.isFinite ? abs(right) : 0
        peaks[index] = max(peaks[index], max(leftPeak, rightPeak))
        frameCount += 1
    }

    public func publish() {
        producerSequence &+= 1
        sequence.store(producerSequence, ordering: .sequentiallyConsistent)
        let count = frameCount == 0 ? 0 : (frameCount - 1) / width + 1
        for index in 0..<count {
            publishedPeaks[index].bits.store(peaks[index].bitPattern, ordering: .sequentiallyConsistent)
        }
        publishedFrames.store(frameCount, ordering: .sequentiallyConsistent)
        publishedWidth.store(width, ordering: .sequentiallyConsistent)
        producerSequence &+= 1
        sequence.store(producerSequence, ordering: .sequentiallyConsistent)
    }

    /// Call outside the audio callback; nil means publication overlapped reads.
    public func snapshot(maximumAttempts: Int = 3) -> AudioWaveformSnapshot? {
        for _ in 0..<max(0, min(16, maximumAttempts)) {
            let before = sequence.load(ordering: .sequentiallyConsistent)
            guard before & 1 == 0 else { continue }
            let frames = publishedFrames.load(ordering: .sequentiallyConsistent)
            let binWidth = publishedWidth.load(ordering: .sequentiallyConsistent)
            let count = frames == 0 ? 0 : (frames - 1) / binWidth + 1
            // Metadata can momentarily belong to different publications.
            guard count <= capacity else { continue }
            var result: [Float] = []
            result.reserveCapacity(count)
            for index in 0..<count {
                result.append(Float(bitPattern: publishedPeaks[index].bits.load(ordering: .sequentiallyConsistent)))
            }
            if before == sequence.load(ordering: .sequentiallyConsistent) {
                return AudioWaveformSnapshot(peaks: result, recordedFrames: frames, framesPerBin: binWidth)
            }
        }
        return nil
    }
}
