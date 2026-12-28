import Foundation

/// What the renderer actually heard, before harmony. Fixed values, no reference storage.
public struct MelodicFrame: Codable, Equatable, Sendable {
    public var first: UInt64 = 0, second: UInt64 = 0, third: UInt64 = 0
    public var expression0 = 0.45, expression1 = 0.45, expression2 = 0.45
    public var bend0 = 0.0, bend1 = 0.0, bend2 = 0.0
    /// Missing in older takes: use the current key as the legacy reference.
    public var harmonyTonic: Int?
    public var patch = SynthPatch()
    /// Decode-only compatibility payload from v3 bass takes. No live voice uses it.
    public var bassPatch: SynthPatch? = nil
    public var touch0: SurfacePoint?, touch1: SurfacePoint?, touch2: SurfacePoint?
    public init() {}
    func word(_ i:Int) -> UInt64 { i == 0 ? first : i == 1 ? second : third }
    func touch(_ i:Int) -> SurfacePoint? { i == 0 ? touch0 : i == 1 ? touch1 : touch2 }
    func expression(_ i:Int) -> Double { i == 0 ? expression0 : i == 1 ? expression1 : expression2 }
    func bend(_ i:Int) -> Double { i == 0 ? bend0 : i == 1 ? bend1 : bend2 }
    var valid: Bool {
        (harmonyTonic == nil || (0...11).contains(harmonyTonic!)) && patch == patch.sanitized && (bassPatch == nil || bassPatch == bassPatch?.sanitized) && (0..<3).allSatisfy {
            (touch($0) == nil || touch($0)!.valid) && expression($0).isFinite && (0...1).contains(expression($0)) && bend($0).isFinite && abs(bend($0)) <= 2
            && (word($0) & 128 == 0 || (24...100).contains(Int(word($0) & 127)))
        }
    }
}
public struct MelodicEvent: Codable, Sendable {
    public var time: Double
    public var state: MelodicFrame
    public init(time:Double,state:MelodicFrame) { self.time = time; self.state = state }
}
public struct MelodicLoopSnapshot: Codable, Sendable {
    public var duration: Double
    public var events: [MelodicEvent]
    public init(duration:Double,events:[MelodicEvent]) { self.duration = duration; self.events = events }
}

/// Audio owns banks; the LiveLooper snapshot handoff also protects this metadata.
/// PCM remains the fallback for legacy recordings and an overflowed event take.
public final class MelodicLoopBank {
    private final class Bank {
        let events = UnsafeMutablePointer<MelodicEvent>.allocate(capacity:16384)
        let attacks = UnsafeMutablePointer<Int>.allocate(capacity:16384)
        var attackCount = 0, attackCursor = 0, forcedIndex = -1
        var count = 0, frames = 0, cursor = -1, lastPosition = -1
        var overflow = false
        var rhythmRevision: UInt64 = 0
        var rhythm: LoopRhythm.Repair?
        var rhythmStartPosition: Int?
        func playbackTime(_ event: Int) -> Double {
            if let rhythm, event >= rhythm.first && event <= rhythm.last {
                return events[event].time + rhythm.shift
            }
            return events[event].time
        }
        var current: SynthRenderer
        var continuations: [SynthRenderer]
        var tailAges = [Int](repeating: -1, count: 4)
        var nextTail = 0
        var lastState = MelodicFrame()
        var lastHarmony: HarmonyChord?
        var notes = [Int](repeating:0,count:3)
        var gates = [Bool](repeating:false,count:3)
        init(rate:Double) {
            attacks.initialize(repeating:0,count:16384)
            events.initialize(repeating:.init(time:0,state:MelodicFrame()),count:16384)
            let controls = AudioControls()
            current = SynthRenderer(sampleRate:rate,controls:controls)
            continuations = (0..<4).map { _ in SynthRenderer(sampleRate:rate,controls:controls) }
        }
        deinit { events.deinitialize(count:16384); events.deallocate(); attacks.deinitialize(count:16384); attacks.deallocate() }
        func resetPlayback() {
            current.resetRecordedPlayback()
            cursor = -1; attackCursor = 0; forcedIndex = -1
            for i in 0..<4 { continuations[i].resetRecordedPlayback(); tailAges[i] = -1 }
            nextTail = 0
        }
        func clear() {
            rhythmRevision = 0; rhythm = nil; rhythmStartPosition = nil
            count = 0; frames = 0; attackCount = 0; cursor = -1; lastPosition = -1; overflow = false
            resetPlayback()
        }
    }
    private var banks: [Bank]
    private let rate: Double
    private var capturing = false
    private var nextRhythmRevision: UInt64 = 0
    private let rhythmMailboxes = (0..<4).map { _ in LoopRhythmMailbox() }

    func rhythmRevisions() -> [UInt64] { banks.prefix(4).map(\.rhythmRevision) }

    func publishRhythm(_ repair: LoopRhythm.Repair?, revision: UInt64, track: Int) {
        rhythmMailboxes[track].publish(repair, for: revision)
    }

    private func identifyTake(_ bank: Bank) {
        nextRhythmRevision &+= 1
        bank.rhythmRevision = nextRhythmRevision
    }

    private func prepareRhythm(track: Int, position: Int) {
        guard track < 4 else { return }
        let bank = banks[track]
        guard bank.lastPosition < 0 || position < bank.lastPosition else {
            bank.rhythmStartPosition = nil
            return
        }
        guard bank.rhythmStartPosition != position else { return }
        bank.rhythmStartPosition = position
        bank.rhythm = rhythmMailboxes[track].read(for: bank.rhythmRevision)
    }
    public init(sampleRate:Double) {
        rate = max(8000,sampleRate)
        banks = (0..<5).map { _ in Bank(rate:max(8000,sampleRate)) }
    }
    public func beginCapture() { banks[4].clear(); capturing = true }
    public func cancelCapture() { capturing = false }
    public var capturedTakeHasEvents: Bool { banks[4].count > 0 && !banks[4].overflow }
    public func append(_ state:MelodicFrame,atFrame frame:Double? = nil) {
        guard capturing else { return }
        let bank = banks[4]
        if bank.count == 0 || state != bank.events[bank.count-1].state {
            if bank.count < 16384 {
                bank.events[bank.count] = .init(time:(frame ?? Double(bank.frames))/rate,state:state)
                if Self.isAttack(state,after:bank.count > 0 ? bank.events[bank.count-1].state : MelodicFrame()) {
                    bank.attacks[bank.attackCount] = bank.count; bank.attackCount += 1
                }
                bank.count += 1
            } else { bank.overflow = true }
        }
        bank.frames += 1
    }
    public func finishCapture(length:Int) {
        capturing = false
        let b = banks[4]; b.frames = length
        while b.count > 0 && b.events[b.count-1].time >= Double(length)/rate { b.count -= 1 }
        if b.overflow { b.count = 0 }
        while b.attackCount > 0 && b.attacks[b.attackCount-1] >= b.count { b.attackCount -= 1 }
    }
    public func commit(track:Int) {
        banks.swapAt(track,4)
        // The replaced take may still be releasing; hand its sounding
        // continuations to free voices of the new take instead of cutting them.
        let old = banks[4], new = banks[track]
        identifyTake(new)
        for i in 0..<4 where old.tailAges[i] >= 0 {
            guard let j = (0..<4).first(where: { new.tailAges[$0] < 0 }) else { break }
            let voice = new.continuations[j]; new.continuations[j] = old.continuations[i]; old.continuations[i] = voice
            new.tailAges[j] = old.tailAges[i]; old.tailAges[i] = -1
        }
        old.clear()
    }
    public func delete(track:Int) { banks[track].clear() }
    public func hasEvents(track:Int) -> Bool { banks[track].count > 0 }
    func playbackFrame(track:Int) -> MelodicFrame { banks[track].lastState }
    public func renderedNote(track:Int,voice:Int) -> Int { banks[track].notes[voice] }
    public func renderedGate(track:Int,voice:Int) -> Bool { banks[track].gates[voice] }
    public func stopPlayback() {
        for b in banks { b.lastPosition = -1; b.rhythmStartPosition = nil; b.resetPlayback() }
    }
    public func sample(track:Int,position:Int,length:Int,harmony:HarmonyChord?,tonic:Int = 60,playbackRate:Double = 1) -> (Float,Float) {
        let b = banks[track]
        guard b.count > 0 else { return (0,0) }
        prepareRhythm(track: track, position: position)
        let wrapped = b.lastPosition >= 0 && position < b.lastPosition
        if wrapped {
            // Four independent continuations. Very short periods fade the oldest
            // tail before its voice is reused; CPU and memory stay bounded.
            b.current.releaseRecordedPlayback()
            let index = b.nextTail
            let prior = b.continuations[index]; b.continuations[index] = b.current; b.current = prior
            b.tailAges[index] = 0; b.nextTail = (index + 1) % 4
            b.current.resetRecordedPlayback()
        }
        if b.lastPosition < 0 || wrapped { b.cursor = -1; b.attackCursor = 0 }
        let time = Double(position)/rate
        while b.cursor+1 < b.count && b.playbackTime(b.cursor+1) <= time+1e-9 { b.cursor += 1 }
        if b.forcedIndex >= 0 { b.cursor = max(b.cursor,b.forcedIndex); b.forcedIndex = -1 }
        while b.attackCursor < b.attackCount && b.attacks[b.attackCursor] <= b.cursor { b.attackCursor += 1 }
        let state = b.cursor >= 0 ? b.events[b.cursor].state : MelodicFrame()
        if b.lastPosition < 0 || wrapped || state != b.lastState || harmony != b.lastHarmony {
            b.current.prepareRecordedFrame(state,harmony:harmony,tonic:tonic)
            // Report the pitch the renderer actually latched for each voice, so
            // a note held across a chord boundary reads as the note being heard.
            for i in 0..<3 { b.notes[i] = b.current.latchedNote(voice:i); b.gates[i] = state.word(i)&128 != 0 }
            b.lastState = state; b.lastHarmony = harmony
        }
        b.lastPosition = position
        let l = b.current.sample(), r = b.current.rightSample
        let tail = sampleContinuations(track:track,length:max(1,Int(Double(length)/playbackRate)))
        return (l+tail.0,r+tail.1)
    }
    public func sampleContinuations(track:Int,length:Int) -> (Float,Float) {
        let b = banks[track]
        var l:Float = 0, r:Float = 0
        let maximumAge = min(Int(rate * 5), max(1, length) * 4)
        let fadeFrames = max(1, Int(rate * 0.003))
        for i in 0..<4 where b.tailAges[i] >= 0 {
            let remaining = maximumAge - b.tailAges[i]
            if remaining <= 0 { b.tailAges[i] = -1; continue }
            let gain = Float(min(1, Double(remaining) / Double(fadeFrames)))
            l += b.continuations[i].sample() * gain
            r += b.continuations[i].rightSample * gain
            b.tailAges[i] += 1
        }
        return (l,r)
    }
    private static func isAttack(_ next:MelodicFrame,after prior:MelodicFrame) -> Bool {
        for i in 0..<3 where next.word(i)&128 != 0 {
            if prior.word(i)&128 == 0 || (next.word(i)>>16)&0xFFFFFF != (prior.word(i)>>16)&0xFFFFFF { return true }
        }
        return false
    }
    /// Only advance within the current period. Phrase boundaries stay exact;
    /// an attack at a boundary can still anchor another part's nearby attack.
    public func nextAttack(track:Int,position:Int,length:Int) -> PlaybackAttack {
        let b = banks[track]
        guard b.attackCount > 0 else { return .none }
        prepareRhythm(track: track, position: position)
        let reset = b.lastPosition < 0 || position < b.lastPosition
        let a = reset ? 0 : b.attackCursor
        guard a < b.attackCount else { return .none }
        let index = b.attacks[a]
        let target = Int((b.playbackTime(index)*rate - 1e-7).rounded(.up))
        let previous = a > 0 ? Int((b.playbackTime(b.attacks[a-1])*rate).rounded()) : Int((b.playbackTime(b.attacks[b.attackCount-1])*rate).rounded())-length
        let next = a+1 < b.attackCount ? Int((b.playbackTime(b.attacks[a+1])*rate).rounded()) : length+Int((b.playbackTime(b.attacks[0])*rate).rounded())
        return .init(frames:max(0,target-position),spacing:min(target-previous,next-target),canAdvance:b.rhythm?.first != index)
    }
    public func advanceNextAttack(track:Int,position:Int,length:Int) {
        let b = banks[track]
        let a = b.lastPosition < 0 || position < b.lastPosition ? 0 : b.attackCursor
        guard a < b.attackCount, b.rhythm?.first != b.attacks[a] else { return }
        b.forcedIndex = b.attacks[a]
    }
    public func snapshot() -> [MelodicLoopSnapshot?] {
        (0..<4).map { i in
            let b = banks[i]
            return b.count == 0 ? nil : .init(duration:Double(b.frames)/rate,events:Array(UnsafeBufferPointer(start:b.events,count:b.count)))
        }
    }
    public static func valid(_ saved:[MelodicLoopSnapshot?]) -> Bool {
        guard saved.count == 4 else { return false }
        for entry in saved {
            guard let s = entry else { continue }
            guard s.duration.isFinite, s.duration >= 0.02, s.duration <= 21_600, !s.events.isEmpty,
                  s.events.count <= 16384, s.events[0].time == 0 else { return false }
            var previous = -1.0
            for e in s.events {
                guard e.time.isFinite, e.time > previous, e.time < s.duration, e.state.valid else { return false }
                previous = e.time
            }
        }
        return true
    }
    @discardableResult public func restore(_ saved:[MelodicLoopSnapshot?]) -> Bool {
        guard Self.valid(saved) else { return false }
        for i in 0..<4 {
            let b = banks[i]; b.clear()
            if let s = saved[i] {
                identifyTake(b)
                b.frames = Int((s.duration*rate).rounded()); b.count = s.events.count
                // A lower output rate may round the period down. Events from
                // a discarded fraction of its last source frame must not sit
                // at/after the new end and poison a later persisted snapshot.
                let end = Double(b.frames)/rate
                while b.count > 1 && s.events[b.count-1].time >= end { b.count -= 1 }
                for j in 0..<b.count {
                    b.events[j] = s.events[j]
                    if Self.isAttack(s.events[j].state,after:j > 0 ? s.events[j-1].state : MelodicFrame()) {
                        b.attacks[b.attackCount] = j; b.attackCount += 1
                    }
                }
            }
        }
        return true
    }
}
