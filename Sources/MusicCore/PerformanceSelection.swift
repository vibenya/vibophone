import Foundation

/// Musical boundary suggestions from audible activity and observed loop wraps.
public struct PerformanceSelection: Equatable, Sendable {
    public static let minimumDuration = 0.25
    public let recent: Range<Int64>
    public let suggested: Range<Int64>?

    public init?(activity: [Bool], binFrames: Int64, sampleRate: Double,
                 available: Range<Int64>, loopBoundaries: [Int64] = []) {
        guard binFrames > 0, sampleRate.isFinite, sampleRate > 0,
              let first = activity.firstIndex(of: true),
              let last = activity.lastIndex(of: true) else { return nil }

        func boundary(_ bin: Int) -> Int64 {
            min(available.upperBound, available.lowerBound + Int64(bin) * binFrames)
        }
        func padded(_ start: Int, _ end: Int) -> Range<Int64> {
            let lower = max(available.lowerBound, boundary(start) - Int64(0.2 * sampleRate))
            let upper = min(available.upperBound, boundary(end + 1) + Int64(0.3 * sampleRate))
            return lower..<upper
        }
        let recentRange = padded(first, last)
        recent = recentRange

        let minimumPause = Int(ceil(0.65 * sampleRate / Double(binFrames)))
        var previous = first
        var phraseStart = first
        for bin in (first...last) where activity[bin] {
            if bin - previous - 1 >= minimumPause { phraseStart = bin }
            previous = bin
        }
        let phrase = padded(phraseStart, last)
        if (phraseStart > first || last < activity.count - minimumPause),
           Double(boundary(last + 1) - boundary(phraseStart)) / sampleRate >= 1.5,
           Double(phrase.count) / sampleRate <= 30 {
            suggested = phrase
            return
        }

        var repeatRange: Range<Int64>?
        let wraps = loopBoundaries.filter { recentRange.contains($0) }.sorted()
        for (start, end) in zip(wraps, wraps.dropFirst()) where end > start {
            if (1.5...30).contains(Double(end - start) / sampleRate) {
                repeatRange = start..<end
            }
        }
        suggested = repeatRange
    }

    public init?(capture: PerformanceCapture.Snapshot, loopBoundaries: [Int64]) {
        let binFrames = max(1, Int64(capture.sampleRate * 0.05))
        var activity: [Bool] = []
        capture.audio.withUnsafeBytes { bytes in
            let frames = bytes.count / 8
            activity.reserveCapacity((frames + Int(binFrames) - 1) / Int(binFrames))
            for start in stride(from: 0, to: frames, by: Int(binFrames)) {
                let end = min(frames, start + Int(binFrames))
                var audible = false
                for channelSample in (start * 2)..<(end * 2) {
                    let sample = bytes.loadUnaligned(fromByteOffset: channelSample * 4, as: Float.self)
                    if abs(sample) >= 0.00056 {
                        audible = true
                        break
                    }
                }
                activity.append(audible)
            }
        }
        self.init(activity: activity, binFrames: binFrames, sampleRate: capture.sampleRate,
                  available: capture.startFrame..<capture.endFrame, loopBoundaries: loopBoundaries)
    }
}
