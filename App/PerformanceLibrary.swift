import AVFoundation
import SwiftUI

enum PerformanceSaveKind { case recent, suggested }

struct PerformanceThumbnail: Codable, Equatable, Sendable {
    let peaks: [Float]
    let chord: HarmonyChord?

    static let binCount = 64

    static func mix(bytes: UnsafeRawBufferPointer) -> [Float] {
        let frames = bytes.count / 8
        guard frames > 0 else { return [] }
        var peaks = [Float](repeating: 0, count: binCount)
        for frame in 0..<frames {
            let offset = frame * 8
            let left = bytes.loadUnaligned(fromByteOffset: offset, as: Float.self)
            let right = bytes.loadUnaligned(fromByteOffset: offset + 4, as: Float.self)
            let peak = max(left.isFinite ? abs(left) : 0, right.isFinite ? abs(right) : 0)
            let bin = frame * binCount / frames
            peaks[bin] = max(peaks[bin], min(1, peak))
        }
        return peaks
    }

    static func fromMix(url: URL, start: Int64, end: Int64) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: true)
        guard start >= 0, start < end, end <= file.length,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192),
              file.processingFormat.channelCount == 2 else { return [] }
        file.framePosition = start
        var result = [Float](repeating: 0, count: binCount)
        let frames = end - start
        var frame = Int64(0)
        while frame < frames {
            let request = AVAudioFrameCount(min(frames - frame, Int64(buffer.frameCapacity)))
            try file.read(into: buffer, frameCount: request)
            guard buffer.frameLength > 0,
                  let data = buffer.audioBufferList.pointee.mBuffers.mData else {
                throw PerformanceLibraryError.unavailable
            }
            let samples = data.assumingMemoryBound(to: Float.self)
            for index in 0..<Int(buffer.frameLength) {
                let bin = Int((frame + Int64(index)) * Int64(binCount) / frames)
                result[bin] = max(result[bin], min(1, max(abs(samples[index * 2]), abs(samples[index * 2 + 1]))))
            }
            frame += Int64(buffer.frameLength)
        }
        return result
    }
}

struct PerformanceTake: Identifiable, Codable, Sendable {
    let id: UUID
    let created: Date
    let sampleRate: Double
    let startFrame: Int64
    let endFrame: Int64
    var trimStart: Int64
    var trimEnd: Int64
    var thumbnail: PerformanceThumbnail? = nil

    var duration: Double { Double(trimEnd - trimStart) / sampleRate }
}

struct PerformanceIdeaSummary: Identifiable, Codable, Sendable {
    let id: UUID
    let updated: Date
    let melodicCount: Int
    let hasHarmony: Bool
    var thumbnail: PerformanceThumbnail? = nil
}

/// The editable workspace uses the same payloads as the instrument's existing
/// autosave. A take carries its own immutable audio and visual events.
struct PerformanceIdea: Codable, Sendable {
    let melody: LoopSnapshot
    let harmony: HarmonyLoopSnapshot?
    let tonic: Int
    let mode: MusicalMode
    let lead: SynthPatch
    let pad: SynthPatch
    let arpeggio: SynthPatch
    let arpeggioEnabled: Bool
    let harmonyGain: Double
    let harmonyMotion: HarmonyMotion
    let followHarmony: Bool
    let speedOffset: Double
    let register: Int
    let upperOctave: Bool
    var thumbnail: PerformanceThumbnail? = nil

    func summary(id: UUID, updated: Date) -> PerformanceIdeaSummary {
        .init(id: id, updated: updated,
              melodicCount: zip(melody.layers, melody.melodies).filter { !$0.0.isEmpty || $0.1 != nil }.count,
              hasHarmony: !(harmony?.events.isEmpty ?? true), thumbnail: thumbnail)
    }
}

struct PerformanceReplayData: Codable, Sendable {
    let touches: [PerformanceTouchEvent]
    let chords: [PerformanceChordEvent]
    let scenes: [PerformanceSceneEvent]
}

enum PerformanceLibraryError: LocalizedError {
    case noRecentPlay, unavailable, invalidTrim, restoreFailed

    var errorDescription: String? {
        switch self {
        case .noRecentPlay: "Play a phrase to make a recent performance available."
        case .unavailable: "This recording or idea could not be opened."
        case .invalidTrim: "Choose a beginning and end at least a quarter second apart."
        case .restoreFailed: "This idea could not be restored."
        }
    }
}

private actor PerformanceLibraryDisk {
    let root: URL
    private let fm = FileManager.default

    init(root: URL) { self.root = root }

    func loadIndex() -> (takes: [PerformanceTake], ideas: [PerformanceIdeaSummary]) {
        let takes = index(in: "Takes", type: PerformanceTake.self).map { take in
            guard take.thumbnail == nil else { return take }
            var updated = take
            let folder = package("Takes", id: take.id)
            let replay = try? decode(PerformanceReplayData.self, at: folder.appendingPathComponent("Replay.json"))
            if let peaks = try? PerformanceThumbnail.fromMix(url: folder.appendingPathComponent("Mix.caf"),
                                                             start: take.trimStart - take.startFrame,
                                                             end: take.trimEnd - take.startFrame) {
                updated.thumbnail = .init(peaks: peaks, chord: replay?.scenes.first?.scene.accent)
                try? encode(updated, at: folder.appendingPathComponent("Info.json"))
            }
            return updated
        }
        let ideas = index(in: "Ideas", type: PerformanceIdeaSummary.self).map { summary in
            guard summary.thumbnail == nil, let idea = try? openIdea(id: summary.id) else { return summary }
            var updated = summary
            updated.thumbnail = Self.ideaThumbnail(idea)
            if updated.thumbnail != nil {
                try? encode(updated, at: package("Ideas", id: summary.id).appendingPathComponent("Info.json"))
            }
            return updated
        }
        return (takes.sorted { $0.created > $1.created }, ideas.sorted { $0.updated > $1.updated })
    }

    func saveTake(capture: PerformanceCapture.Snapshot, scenes: [PerformanceSceneEvent],
                  range: Range<Int64>) throws -> PerformanceTake {
        let available = capture.startFrame..<capture.endFrame
        guard !range.isEmpty, range.clamped(to: available) == range else { throw PerformanceLibraryError.noRecentPlay }
        let startByte = Int(range.lowerBound - capture.startFrame) * 8
        let endByte = Int(range.upperBound - capture.startFrame) * 8
        let replay = PerformanceReplayData(touches: capture.touches.prefix { $0.frame < range.upperBound }.map { $0 },
                                           chords: capture.chords.prefix { $0.frame < range.upperBound }.map { $0 },
                                           scenes: scenesForSave(scenes, range: range))
        let peaks = capture.audio.withUnsafeBytes {
            PerformanceThumbnail.mix(bytes: UnsafeRawBufferPointer(rebasing: $0[startByte..<endByte]))
        }
        let take = PerformanceTake(id: UUID(), created: Date(), sampleRate: capture.sampleRate,
                                   startFrame: range.lowerBound, endFrame: range.upperBound,
                                   trimStart: range.lowerBound, trimEnd: range.upperBound,
                                   thumbnail: .init(peaks: peaks, chord: replay.scenes.first?.scene.accent))
        try withNewPackage("Takes", id: take.id) { folder in
            try Self.writeCAF(capture.audio, sampleRate: capture.sampleRate, bytes: startByte..<endByte,
                              to: folder.appendingPathComponent("Mix.caf"))
            try encode(replay, at: folder.appendingPathComponent("Replay.json"))
            try encode(take, at: folder.appendingPathComponent("Info.json"))
        }
        return take
    }

    private func scenesForSave(_ scenes: [PerformanceSceneEvent], range: Range<Int64>) -> [PerformanceSceneEvent] {
        let firstAfter = scenes.firstIndex { $0.frame > range.lowerBound } ?? scenes.count
        return Array(scenes.dropFirst(max(0, firstAfter - 1)).prefix { $0.frame < range.upperBound })
    }

    private static func writeCAF(_ audio: Data, sampleRate: Double, bytes: Range<Int>, to url: URL) throws {
        guard bytes.lowerBound >= 0, bytes.upperBound <= audio.count, bytes.count % 8 == 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                         channels: 2, interleaved: true),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw PerformanceLibraryError.unavailable
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: true)
        try audio.withUnsafeBytes { raw in
            for offset in stride(from: bytes.lowerBound, to: bytes.upperBound, by: 8192 * 8) {
                try Task.checkCancellation()
                let length = min(8192 * 8, bytes.upperBound - offset)
                buffer.frameLength = AVAudioFrameCount(length / 8)
                guard let destination = buffer.mutableAudioBufferList.pointee.mBuffers.mData,
                      let source = raw.baseAddress else { throw PerformanceLibraryError.unavailable }
                destination.copyMemory(from: source.advanced(by: offset), byteCount: length)
                try file.write(from: buffer)
            }
        }
    }

    func setTrim(id: UUID, start: Int64, end: Int64) throws -> PerformanceTake {
        let url = package("Takes", id: id).appendingPathComponent("Info.json")
        var take = try decode(PerformanceTake.self, at: url)
        guard start >= take.startFrame, end <= take.endFrame, end > start,
              end - start >= min(take.endFrame - take.startFrame, Int64(PerformanceSelection.minimumDuration * take.sampleRate)) else {
            throw PerformanceLibraryError.invalidTrim
        }
        take.trimStart = start
        take.trimEnd = end
        let peaks = try PerformanceThumbnail.fromMix(url: url.deletingLastPathComponent().appendingPathComponent("Mix.caf"),
                                                     start: start - take.startFrame, end: end - take.startFrame)
        take.thumbnail = .init(peaks: peaks, chord: take.thumbnail?.chord)
        try encode(take, at: url)
        return take
    }

    func openTake(id: UUID) throws -> (url: URL, replay: PerformanceReplayData) {
        let folder = package("Takes", id: id)
        let url = folder.appendingPathComponent("Mix.caf")
        guard fm.fileExists(atPath: url.path) else { throw PerformanceLibraryError.unavailable }
        return (url, try decode(PerformanceReplayData.self, at: folder.appendingPathComponent("Replay.json")))
    }

    func archive(_ idea: PerformanceIdea) throws -> PerformanceIdeaSummary {
        var summary = idea.summary(id: UUID(), updated: Date())
        if summary.thumbnail == nil { summary.thumbnail = Self.ideaThumbnail(idea) }
        try withNewPackage("Ideas", id: summary.id) { folder in
            try encode(idea, at: folder.appendingPathComponent("Workspace.json"))
            try encode(summary, at: folder.appendingPathComponent("Info.json"))
        }
        return summary
    }

    private static func ideaThumbnail(_ idea: PerformanceIdea) -> PerformanceThumbnail? {
        let source = idea.melody.layers.max { $0.count < $1.count }
        let chord = HarmonyChord(root: 48 + idea.tonic, minor: idea.mode == .minor)
        if let source, !source.isEmpty {
            return .init(peaks: source.withUnsafeBytes { PerformanceThumbnail.mix(bytes: $0) }, chord: chord)
        }
        if let melody = idea.melody.melodies.compactMap({ $0 }).max(by: { $0.duration < $1.duration }),
           melody.duration > 0 {
            let peaks = (0..<PerformanceThumbnail.binCount).map { index in
                let time = Double(index) / Double(PerformanceThumbnail.binCount) * melody.duration
                guard let state = melody.events.last(where: { $0.time <= time })?.state else { return Float(0) }
                return Float((0..<3).filter { state.word($0) & 128 != 0 }.count) / 3
            }
            return .init(peaks: peaks, chord: chord)
        }
        return idea.harmony.flatMap { Self.harmonyThumbnail($0, chord: chord) }
    }

    nonisolated static func harmonyThumbnail(_ harmony: HarmonyLoopSnapshot, chord: HarmonyChord) -> PerformanceThumbnail? {
        guard harmony.duration > 0, !harmony.events.isEmpty else { return nil }
        var peaks = [Float](repeating: 0, count: PerformanceThumbnail.binCount)
        for event in harmony.events {
            let fraction = event.time / harmony.duration
            guard (0..<1).contains(fraction) else { continue }
            let bin = Int(fraction * Double(peaks.count))
            peaks[bin] = max(peaks[bin], Float(event.chord.rootPitchClass + 5) / 17)
        }
        return .init(peaks: peaks, chord: chord)
    }

    func openIdea(id: UUID) throws -> PerformanceIdea {
        try decode(PerformanceIdea.self, at: package("Ideas", id: id).appendingPathComponent("Workspace.json"))
    }

    private func package(_ collection: String, id: UUID) -> URL {
        root.appendingPathComponent(collection, isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func index<T: Decodable>(in collection: String, type: T.Type) -> [T] {
        let folder = root.appendingPathComponent(collection, isDirectory: true)
        let folders = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return folders.compactMap { url in
            guard UUID(uuidString: url.lastPathComponent) != nil else { return nil }
            return try? decode(type, at: url.appendingPathComponent("Info.json"))
        }
    }

    private func withNewPackage(_ collection: String, id: UUID, write: (URL) throws -> Void) throws {
        let destination = package(collection, id: id)
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".\(id.uuidString).partial", isDirectory: true)
        try fm.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporary) }
        try write(temporary)
        try Task.checkCancellation()
        try fm.moveItem(at: temporary, to: destination)
    }

    private func encode<T: Encodable>(_ value: T, at url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    private func decode<T: Decodable>(_ type: T.Type, at url: URL) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}

@MainActor
final class PerformanceLibrary: ObservableObject {
    @Published private(set) var takes: [PerformanceTake] = []
    @Published private(set) var ideas: [PerformanceIdeaSummary] = []
    @Published private(set) var currentIdea: PerformanceIdeaSummary?
    @Published private(set) var currentIdeaSavingError = false

    private let disk: PerformanceLibraryDisk
    private let currentID = UUID()
    private var workspace: PerformanceIdea?

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = support.appendingPathComponent("PerformanceLibrary", isDirectory: true)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--reset-performance-library") {
            try? FileManager.default.removeItem(at: root)
        }
        #endif
        disk = PerformanceLibraryDisk(root: root)
        Task { [weak self] in
            guard let self else { return }
            let index = await disk.loadIndex()
            takes = index.takes
            ideas = index.ideas
        }
    }

    func updateWorkspace(_ idea: PerformanceIdea, error: Bool) {
        let summary = idea.summary(id: currentID, updated: Date())
        workspace = summary.melodicCount > 0 || summary.hasHarmony ? idea : nil
        currentIdea = workspace == nil ? nil : summary
        setWorkspaceSavingError(error)
    }

    nonisolated static func harmonyThumbnail(_ harmony: HarmonyLoopSnapshot, chord: HarmonyChord) -> PerformanceThumbnail? {
        PerformanceLibraryDisk.harmonyThumbnail(harmony, chord: chord)
    }

    func setWorkspaceSavingError(_ error: Bool) {
        if currentIdeaSavingError != error { currentIdeaSavingError = error }
    }

    func archiveIdea() async throws {
        guard let workspace else { throw PerformanceLibraryError.unavailable }
        ideas.insert(try await disk.archive(workspace), at: 0)
    }

    func idea(id: UUID) async throws -> PerformanceIdea { try await disk.openIdea(id: id) }

    func save(_ capture: PerformanceCapture.Snapshot, scenes: [PerformanceSceneEvent],
              range: Range<Int64>) async throws -> PerformanceTake {
        let take = try await disk.saveTake(capture: capture, scenes: scenes, range: range)
        takes.insert(take, at: 0)
        return take
    }

    func updateTrim(id: UUID, start: Int64, end: Int64) async throws -> PerformanceTake {
        let take = try await disk.setTrim(id: id, start: start, end: end)
        if let index = takes.firstIndex(where: { $0.id == id }) { takes[index] = take }
        return take
    }

    func makePreview(for take: PerformanceTake) async throws -> PerformancePreview {
        let (url, replay) = try await disk.openTake(id: take.id)
        return try PerformancePreview(take: take, url: url, replay: replay)
    }

    func export(_ take: PerformanceTake, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let (url, replay) = try await disk.openTake(id: take.id)
        return try await PerformanceVideoExporter.export(audioURL: url, sampleRate: take.sampleRate, startFrame: take.startFrame,
                                                         range: take.trimStart..<take.trimEnd, touches: replay.touches,
                                                         chords: replay.chords, scenes: replay.scenes, progress: progress)
    }
}
