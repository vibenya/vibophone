import Foundation
import Synchronization

public struct HarmonyEvent: Codable, Equatable, Sendable {
    public var time: Double
    public var chord: HarmonyChord
    public init(time: Double, chord: HarmonyChord) { self.time = time; self.chord = chord }
}
public struct HarmonyLoopSnapshot: Codable, Equatable, Sendable {
    public var schema = 2
    public var duration: Double
    public var events: [HarmonyEvent]
    public var muted: Bool
    public var chord: HarmonyChord
    public init(duration: Double, events: [HarmonyEvent], muted: Bool, chord: HarmonyChord) {
        self.duration = duration; self.events = events; self.muted = muted; self.chord = chord
    }
}

/// Single UI writer owns recording and persistence. A seqlock publishes an
/// immutable timeline into fixed atomic slots. Audio copies into a spare bank
/// and only swaps on a coherent read; snapshot never reads audio-owned arrays.
public final class HarmonyLoop: @unchecked Sendable {
    public static let capacity = 256
    public static let maximumPersistedDuration = 86_400.0
    private let rate: Double
    private var events: [HarmonyEvent] = []
    private var scratch: [HarmonyEvent] = []
    private var captureStart: Double?
    private var captureLastTime = 0.0, captureTime = 0.0, captureRate = 1.0
    private var playbackStartTime: Double?
    private let startDeadline = Atomic<UInt64>(Double.nan.bitPattern)
    public private(set) var armed = false
    public var recording: Bool { captureStart != nil }
    public private(set) var duration = 0.0
    public private(set) var playing = false
    public private(set) var muted = false
    public var occupied: Bool { !events.isEmpty }
    private var selected: HarmonyChord
    private var transportRevision: UInt64 = 0
    private let sequence = Atomic<UInt64>(0)
    private let configuration = Atomic<UInt64>(0)
    private let period = Atomic<UInt64>(0)
    private let transposition = Atomic<Int>(0)
    private let contextRevision = Atomic<UInt64>(0)
    private let rhythmRevision = Atomic<UInt64>(0)
    private let rhythmMailbox = LoopRhythmMailbox()
    private var timelineRevision: UInt64 = 0
    private var audioTimelineRevision: UInt64 = 0
    private var rhythm: LoopRhythm.Repair?
    private var rhythmAtSeam = false
    private var selectedContextRevision: UInt64 = 0, audioContextRevision: UInt64 = 0
    private var totalTransposition = 0, audioTransposition = 0
    private let eventWords: [AtomicEvent]
    private let publishedChord: Atomic<UInt64>
    // One atomic read ties the audio phase to the actually heard event. Low
    // 32 bits hold normalized phase, next 9 hold event index + 1, top 23 carry
    // the command sequence. A pending edited timeline cannot reuse an old index.
    private let publishedPlayback = Atomic<UInt64>(0)
    private static let phaseMask = UInt64(UInt32.max)
    private static let playbackSequenceMask: UInt64 = 0x7FFFFF
    private var received: UInt64 = .max
    private var audioTransport: UInt64 = .max
    private var bank: UnsafeMutablePointer<UInt64>
    private var spare: UnsafeMutablePointer<UInt64>
    private var audioCount = 0, eventIndex = 0, forcedEvent = -1
    private var firstFrame = true
    private var audioDuration = 0.0, phase = 0.0
    private var audioPlaying = false, audioMuted = false
    private var audioPlaybackRate = 1.0, startDelayFrames = 0
    private var awaitingStart = false
    public private(set) var activeChord: HarmonyChord
    public var audible: Bool { !audioMuted }
    public var currentChord: HarmonyChord { HarmonyChord(word:publishedChord.load(ordering:.acquiring)) }
    public var position: Double {
        Double(publishedPlayback.load(ordering:.acquiring) & Self.phaseMask)/Double(Self.phaseMask)
    }
    private var playbackSnapshot: (position: Double, eventIndex: Int?, awaitingStart: Bool) {
        let word = publishedPlayback.load(ordering:.acquiring)
        let phase = Double(word & Self.phaseMask)/Double(Self.phaseMask)
        let index = Int((word >> 32) & 511)-1
        let matchesTimeline = word >> 41 == sequence.load(ordering:.acquiring) & Self.playbackSequenceMask
        return (phase,matchesTimeline && events.indices.contains(index) ? index : nil,
                matchesTimeline && index == 510)
    }
    public init(sampleRate: Double, initialChord: HarmonyChord) {
        rate = sampleRate.isFinite ? max(8000,sampleRate) : 48000
        selected = initialChord; activeChord = initialChord
        publishedChord = Atomic(initialChord.word)
        eventWords = (0..<Self.capacity).map { _ in AtomicEvent() }
        bank = .allocate(capacity:Self.capacity); spare = .allocate(capacity:Self.capacity)
        bank.initialize(repeating:0,count:Self.capacity); spare.initialize(repeating:0,count:Self.capacity)
        scratch.reserveCapacity(Self.capacity); events.reserveCapacity(Self.capacity)
        publish()
    }
    deinit { bank.deinitialize(count:Self.capacity); bank.deallocate(); spare.deinitialize(count:Self.capacity); spare.deallocate() }
    /// UI writer: integrate canonical musical time before accepting a new
    /// shared speed. Existing events never get rescaled or quantized.
    public func setCaptureRate(_ multiplier: Double, atTime: Double) {
        guard multiplier.isFinite, atTime.isFinite else { return }
        if recording {
            guard atTime >= captureLastTime else { return }
            captureTime = captureElapsed(atTime:atTime); captureLastTime = atTime
        }
        captureRate = min(2,max(0.5,multiplier))
    }
    private func captureElapsed(atTime: Double) -> Double {
        captureTime + max(0,atTime-captureLastTime)*captureRate
    }
    public func arm(atTime: Double) {
        guard atTime.isFinite else { return }
        armed = true; captureStart = nil; scratch.removeAll(keepingCapacity:true)
    }
    public func select(_ chord: HarmonyChord, atTime: Double) {
        guard atTime.isFinite, chord.valid else { return }
        if recording {
            guard atTime >= captureLastTime else { return }
            let elapsed = (captureElapsed(atTime:atTime)*1_000_000).rounded()/1_000_000
            guard elapsed >= (scratch.last?.time ?? 0) else { return }
            captureTime = captureElapsed(atTime:atTime); captureLastTime = atTime
        }
        selected = chord; playbackStartTime = nil
        // A new performed choice takes over from playback immediately.
        playing = false; transportRevision &+= 1
        if armed {
            captureStart = atTime; captureLastTime = atTime; captureTime = 0
            armed = false; scratch.append(.init(time:0,chord:chord))
        } else if recording {
            // Timeline publication uses microseconds. Coalesce simultaneous
            // choices before persistence so zero-length chords cannot create
            // duplicate timestamps or misleading orbit markers.
            let elapsed = (captureTime*1_000_000).rounded()/1_000_000
            if scratch.last?.chord != chord {
                if scratch.last?.time == elapsed { scratch.removeLast() }
                if scratch.last?.chord != chord {
                    if scratch.count < Self.capacity { scratch.append(.init(time:elapsed,chord:chord)) }
                    else { cancelCapture() } // capacity exhaustion preserves the previous loop
                }
            }
        }
        publish()
    }
    public func release(atTime: Double, commit: Bool = true, groove: HarmonyGrooveSnapshot? = nil) {
        defer { cancelCapture() }
        guard commit, atTime.isFinite, recording, atTime >= captureLastTime else { return }
        let elapsed = captureElapsed(atTime:atTime)
        var length = elapsed
        guard length.isFinite, length >= 0.020, length <= Self.maximumPersistedDuration else { return }
        playbackStartTime = nil
        if let aligned = groove?.alignedDuration(length,minimum:scratch.last?.time ?? 0,
                                                 playbackRate:captureRate,requestedAt:atTime) {
            length = aligned
            playbackStartTime = atTime+(aligned-elapsed)/captureRate
        }
        let retained = scratch.filter { $0.time < length }
        guard !retained.isEmpty else { return }
        events = retained; duration = length; playing = true; transportRevision &+= 1
        updateRhythm()
        publish()
    }
    private func cancelCapture() { armed = false; captureStart = nil; scratch.removeAll(keepingCapacity:true) }
    public func setPlaying(_ value: Bool) {
        if playing && !value { selected = timelineChord }
        if !value { playbackStartTime = nil }
        playing = value; publish()
    }
    /// Read the main-thread timeline at the published phase so a pending key
    /// or mode change cannot be replaced by the previous audio-buffer chord
    /// when pause/suspension immediately requests a persistence snapshot.
    private var timelineChord: HarmonyChord {
        let playback = playbackSnapshot
        if playback.awaitingStart || (playbackStartTime != nil && playback.eventIndex == nil) { return selected }
        if let index = playback.eventIndex { return events[index].chord }
        let time = playback.position*duration
        return events.last(where: { $0.time <= time })?.chord ?? selected
    }
    public func setMuted(_ value: Bool) { muted = value; publish() }
    public func clear() {
        cancelCapture(); events.removeAll(keepingCapacity:true); duration = 0; playing = false; playbackStartTime = nil
        transportRevision &+= 1
        updateRhythm()
        publish()
    }
    /// Shift the complete performed progression; keep its period and phase.
    public func transpose(semitones: Int) {
        let shift = semitones % 12
        guard shift != 0 else { return }
        selected = selected.transposed(semitones:shift)
        for i in events.indices { events[i].chord = events[i].chord.transposed(semitones:shift) }
        for i in scratch.indices { scratch[i].chord = scratch[i].chord.transposed(semitones:shift) }
        totalTransposition &+= shift
        publish()
    }
    /// Main/UI writer only, like snapshot(). Audio-owned arrays are never read.
    /// During capture, exact performed changes replace the saved-loop preview.
    /// Before closure the span doubles, keeping marker geometry stable between
    /// extensions; closure establishes the exact, freely performed period.
    public func presentation(atTime: Double) -> HarmonyLoopPresentation {
        if recording {
            let elapsed = atTime.isFinite ? captureElapsed(atTime:atTime) : captureTime
            var span = 2.0
            while span < elapsed && span < Self.maximumPersistedDuration { span *= 2 }
            return .init(events:scratch,timelineDuration:span,position:elapsed/span,
                         recording:true,armed:false,playing:false)
        }
        let playback = playbackSnapshot
        return .init(events:events,timelineDuration:duration,position:playback.position,
                     recording:false,armed:armed,playing:playing,activeEventIndex:playback.eventIndex,
                     awaitingStart:playback.awaitingStart || (playing && playbackStartTime.map { atTime < $0 } == true))
    }
    /// Reinterpret the existing performance in the new harmonic vocabulary.
    /// Its human timing, playback phase and transport state are preserved.
    public func reconcile(with circle: HarmonyCircle) {
        selected = circle.reconciled(playing ? timelineChord : selected)
        func mapped(_ source: [HarmonyEvent]) -> [HarmonyEvent] {
            var result: [HarmonyEvent] = []
            result.reserveCapacity(source.count)
            for event in source {
                let chord = circle.reconciled(event.chord)
                if result.last?.chord != chord { result.append(.init(time:event.time,chord:chord)) }
            }
            return result
        }
        events = mapped(events); scratch = mapped(scratch)
        selectedContextRevision &+= 1
        updateRhythm()
        publish()
    }
    public func snapshot() -> HarmonyLoopSnapshot { .init(duration:duration,events:events,muted:muted,chord:selected) }
    @discardableResult public func restore(_ value: HarmonyLoopSnapshot) -> Bool {
        guard [1,2].contains(value.schema), value.duration.isFinite,
              (0...Self.maximumPersistedDuration).contains(value.duration),
              value.events.count <= Self.capacity, value.chord.valid,
              value.events.isEmpty ? value.duration == 0 : value.duration >= 0.02 else { return false }
        var previous = -1.0
        for event in value.events {
            guard event.time.isFinite, event.time >= 0, event.time > previous,
                  event.time < value.duration, event.chord.valid else { return false }
            previous = event.time
        }
        guard value.events.isEmpty || value.events[0].time == 0 else { return false }
        cancelCapture(); duration = value.duration; events = value.events; muted = value.muted
        selected = value.chord; playing = false; playbackStartTime = nil; transportRevision &+= 1
        updateRhythm()
        publish()
        return true
    }
    private func updateRhythm() {
        timelineRevision &+= 1
        rhythmMailbox.publish(LoopRhythm.harmony(snapshot()).first, for: timelineRevision)
    }

    private func publish() {
        let old = sequence.load(ordering:.sequentiallyConsistent)
        sequence.store(old &+ 1,ordering:.sequentiallyConsistent)
        for (index,event) in events.enumerated() {
            let micros = UInt64((event.time*1_000_000).rounded())
            eventWords[index].value.store((micros << 8)|event.chord.word,ordering:.sequentiallyConsistent)
        }
        period.store(duration.bitPattern,ordering:.sequentiallyConsistent)
        startDeadline.store((playbackStartTime ?? .nan).bitPattern,ordering:.sequentiallyConsistent)
        transposition.store(totalTransposition,ordering:.sequentiallyConsistent)
        contextRevision.store(selectedContextRevision,ordering:.sequentiallyConsistent)
        rhythmRevision.store(timelineRevision, ordering: .sequentiallyConsistent)
        let flags = UInt64(events.count) | (playing ? 1<<9 : 0) | (muted ? 1<<10 : 0)
        configuration.store(flags | (selected.word << 11) | ((transportRevision & 0xFFFFFFFF) << 24),ordering:.sequentiallyConsistent)
        sequence.store(old &+ 2,ordering:.sequentiallyConsistent)
    }
    /// atTime shares the host clock contract with the other audio engines;
    /// event durations are already relative to the first performed chord.
    public func prepareBuffer(atTime: Double = 0, playbackRate: Double = 1) {
        audioPlaybackRate = playbackRate.isFinite ? min(2,max(0.5,playbackRate)) : 1
        for _ in 0..<2 {
            let before = sequence.load(ordering:.sequentiallyConsistent)
            if before == received { return }; if before & 1 != 0 { continue }
            let config = configuration.load(ordering:.sequentiallyConsistent)
            let count = min(Self.capacity,Int(config & 511))
            let duration = Double(bitPattern:period.load(ordering:.sequentiallyConsistent))
            let deadline = Double(bitPattern:startDeadline.load(ordering:.sequentiallyConsistent))
            let tuning = transposition.load(ordering:.sequentiallyConsistent)
            let context = contextRevision.load(ordering:.sequentiallyConsistent)
            let timeline = rhythmRevision.load(ordering: .sequentiallyConsistent)
            for i in 0..<count { spare[i] = eventWords[i].value.load(ordering:.sequentiallyConsistent) }
            guard before == sequence.load(ordering:.sequentiallyConsistent) else { continue }
            let old = bank; bank = spare; spare = old
            audioCount = count; audioDuration = duration; audioPlaying = config & (1<<9) != 0; audioMuted = config & (1<<10) != 0
            activeChord = activeChord.transposed(semitones:tuning &- audioTransposition)
            audioTransposition = tuning
            if timeline != audioTimelineRevision {
                audioTimelineRevision = timeline
                rhythm = nil
            }
            if context != audioContextRevision {
                activeChord = HarmonyChord(word:config >> 11)
                audioContextRevision = context
                eventIndex = 0; forcedEvent = -1
            }
            let revision = config >> 24
            if revision != audioTransport {
                phase = 0; eventIndex = 0; forcedEvent = -1; firstFrame = true; audioTransport = revision
                rhythmAtSeam = false
                rhythm = rhythmMailbox.read(for: audioTimelineRevision)
                startDelayFrames = 0; awaitingStart = false
                activeChord = HarmonyChord(word:config >> 11)
                if audioPlaying && deadline.isFinite && atTime.isFinite && audioDuration > 0 {
                    let elapsed = atTime-deadline
                    if elapsed < 0 {
                        startDelayFrames = max(0,Int((-elapsed*rate).rounded()))
                        awaitingStart = startDelayFrames > 0
                    } else {
                        phase = (elapsed*audioPlaybackRate).truncatingRemainder(dividingBy:audioDuration)
                        firstFrame = phase < 0.5*audioPlaybackRate/rate
                    }
                }
            }
            if !audioPlaying { awaitingStart = false; startDelayFrames = 0 }
            if audioPlaying && audioCount > 0 && !awaitingStart {
                eventIndex = min(eventIndex,count-1)
                while eventIndex+1 < count && eventTime(eventIndex+1) <= phase { eventIndex += 1 }
                activeChord = HarmonyChord(word:bank[eventIndex])
            }
            publishedChord.store(activeChord.word,ordering:.releasing)
            received = before; publishPlayback(); return
        }
    }
    /// Audio thread only. Normalized phase publication stays precise for long loops.
    private func publishPlayback() {
        let fraction = audioDuration > 0 ? min(1,max(0,phase/audioDuration)) : 0
        let phaseWord = UInt64(fraction*Double(Self.phaseMask))
        let indexWord = UInt64(awaitingStart ? 511 : audioPlaying && audioCount > 0 ? eventIndex+1 : 0) << 32
        let revisionWord = (received & Self.playbackSequenceMask) << 41
        publishedPlayback.store(revisionWord | indexWord | phaseWord,ordering:.releasing)
    }
    private func eventTime(_ index: Int) -> Double {
        let raw = Double(bank[index] >> 8) / 1_000_000
        guard let rhythm, rhythm.first == index else { return raw }
        return raw + rhythm.shift
    }

    private func prepareRhythmAtSeam() {
        guard !rhythmAtSeam else { return }
        rhythmAtSeam = true
        rhythm = rhythmMailbox.read(for: audioTimelineRevision)
    }
    public func nextPlaybackAttack() -> PlaybackAttack {
        guard audioPlaying && !audioMuted && !awaitingStart && audioCount > 0 && audioDuration > 0 else { return .none }
        let wrapped = phase+0.5*audioPlaybackRate/rate >= audioDuration
        if firstFrame || wrapped { prepareRhythmAtSeam() }
        let index = firstFrame || wrapped ? 0 : eventIndex+1
        guard index < audioCount else { return .none }
        let p = wrapped ? 0 : phase
        let previous = index > 0 ? eventTime(index-1) : eventTime(audioCount-1)-audioDuration
        let next = index+1 < audioCount ? eventTime(index+1) : audioDuration+eventTime(0)
        return .init(frames:max(0,Int(((eventTime(index)-p)*rate/audioPlaybackRate).rounded())),
                     spacing:Int((min(eventTime(index)-previous,next-eventTime(index))*rate/audioPlaybackRate).rounded()),
                     canAdvance:rhythm?.first != index)
    }
    /// Audio thread, after sample(), on a due arpeggio attack only. Read the
    /// next chord without advancing the tape or looking into the next repeat.
    public func upcomingArpeggioChord() -> HarmonyChord? {
        let next = eventIndex + 1
        guard audioPlaying, !audioMuted, !awaitingStart, !firstFrame, next < audioCount, rhythm?.first != next else { return nil }
        let step = audioPlaybackRate / rate
        let renderedPhase = phase - step
        let time = eventTime(next)
        let tolerance = Double(max(1, Int(rate * 0.012))) * step
        let distance = time - renderedPhase
        guard distance > 0, distance <= tolerance + 1e-9 else { return nil }
        let following = next + 1 < audioCount ? eventTime(next + 1) : audioDuration
        guard min(time - eventTime(eventIndex), following - time) > tolerance else { return nil }
        let upcoming = HarmonyChord(word: bank[next])
        return upcoming == activeChord ? nil : upcoming
    }

    public func advancePlaybackAttack() {
        guard audioPlaying, !awaitingStart, !firstFrame, rhythm?.first != eventIndex + 1,
              phase + 0.5 * audioPlaybackRate / rate < audioDuration,
              eventIndex + 1 < audioCount else { return }
        forcedEvent = eventIndex+1
    }
    /// Returns the chord governing this frame, then advances the independent loop.
    public func sample() -> HarmonyChord {
        if audioPlaying && audioCount > 0 && audioDuration > 0 {
            if awaitingStart {
                if startDelayFrames > 0 {
                    startDelayFrames -= 1
                    return activeChord
                }
                awaitingStart = false
            }
            let wrapped = phase + 0.5 * audioPlaybackRate / rate >= audioDuration
            if firstFrame || wrapped { prepareRhythmAtSeam() }
            if wrapped {
                // Carry fractional frames across the seam. Rounding every
                // cycle to zero makes independently sized loops drift at speed.
                phase -= audioDuration; eventIndex = 0
            }
            while eventIndex+1 < audioCount && eventTime(eventIndex+1) <= phase+0.5*audioPlaybackRate/rate { eventIndex += 1 }
            if forcedEvent >= 0 { eventIndex = max(eventIndex,forcedEvent); forcedEvent = -1 }
            firstFrame = false
            rhythmAtSeam = false
            let chord = HarmonyChord(word:bank[eventIndex])
            if chord != activeChord { activeChord = chord; publishedChord.store(chord.word,ordering:.releasing) }
            phase += audioPlaybackRate/rate
            publishPlayback()
        }
        return activeChord
    }
}
private final class AtomicEvent: @unchecked Sendable { let value = Atomic<UInt64>(0) }
