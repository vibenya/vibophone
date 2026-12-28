import Foundation
import Synchronization

/// V4 adds natural continuation PCM without changing performed repeat periods.
/// V2/V3 audio migrates without retiming and has no fabricated release tail.
public struct LoopSnapshot: Codable, Sendable {
    public var version = 7
    public var sampleRate: Double
    public var muted: Int
    public var layers: [Data]
    public var positions: [Int]
    public var tails: [Data]
    public var tailAges: [Int]
    public var gains: [Float]
    public var melodies: [MelodicLoopSnapshot?]
    public init(sampleRate: Double, muted: Int, layers: [Data], positions: [Int], tails: [Data] = [Data(),Data(),Data(),Data()], tailAges: [Int] = [0,0,0,0], gains: [Float] = [1,1,1,1], melodies: [MelodicLoopSnapshot?] = [nil,nil,nil,nil]) {
        self.sampleRate = sampleRate; self.muted = muted; self.layers = layers; self.positions = positions; self.tails = tails; self.tailAges = tailAges; self.gains = gains; self.melodies = melodies
    }
    private enum CodingKeys: String, CodingKey { case version, sampleRate, muted, layers, positions, tails, tailAges, gains, melodies }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self,forKey:.version)
        sampleRate = try c.decode(Double.self,forKey:.sampleRate)
        muted = try c.decode(Int.self,forKey:.muted)
        layers = try c.decode([Data].self,forKey:.layers)
        positions = try c.decodeIfPresent([Int].self,forKey:.positions) ?? [0,0,0,0]
        tails = try c.decodeIfPresent([Data].self,forKey:.tails) ?? [Data(),Data(),Data(),Data()]
        tailAges = try c.decodeIfPresent([Int].self,forKey:.tailAges) ?? [0,0,0,0]
        gains = try c.decodeIfPresent([Float].self,forKey:.gains) ?? [1,1,1,1]
        melodies = try c.decodeIfPresent([MelodicLoopSnapshot?].self,forKey:.melodies) ?? [nil,nil,nil,nil]
    }
}

/// UI is the sole command producer; audio is the sole consumer. Acquire/release
/// ownership protects plain command slots, including down/up in the same buffer.
private final class LoopCommands: @unchecked Sendable {
    struct Command { var code = 0; var track = 0; var time = -Double.infinity; var contact: UInt64 = 0 }
    private let slots = UnsafeMutablePointer<Command>.allocate(capacity:64)
    private let head = Atomic<Int>(0)
    private let tail = Atomic<Int>(0)
    let overflow = Atomic<Bool>(false)
    init() { slots.initialize(repeating:Command(),count:64) }
    deinit { slots.deinitialize(count:64); slots.deallocate() }
    func send(_ code: Int, track: Int = 0, time: Double? = nil, contact: UInt64 = 0) {
        let w = tail.load(ordering:.relaxed), r = head.load(ordering:.acquiring)
        guard w-r < 64 else { overflow.store(true,ordering:.releasing); return }
        slots[w & 63] = Command(code:code,track:track,time:time?.isFinite == true ? time! : -.infinity,contact:contact)
        tail.store(w+1,ordering:.releasing)
    }
    func peek() -> Command? {
        let r = head.load(ordering:.relaxed)
        guard r < tail.load(ordering:.acquiring) else { return nil }
        return slots[r & 63]
    }
    func pop() { head.store(head.load(ordering:.relaxed)+1,ordering:.releasing) }
    func discard() { head.store(tail.load(ordering:.acquiring),ordering:.releasing) }
}

/// Four independent loops. All audio and history storage is allocated before
/// rendering. Holds capture only live synth audio; existing loops keep playing.
/// The snapshot handoff protects completed banks, never delays capture, and lets
/// a released take play from scratch until its bank can be committed safely.
public final class LiveLooper: @unchecked Sendable {
    private final class PublishedSlot {
        let length = Atomic<Int>(0)
        let position = Atomic<Int>(0)
        let gain = Atomic<Float>(1)
    }
    private var eventSource: SynthRenderer?
    private var melodies: MelodicLoopBank?
    public var playbackTonic = 60 // fallback for legacy event takes; audio thread only
    public var playbackHarmony: HarmonyChord? // audio thread only
    private let rate: Double
    private let capacity: Int
    private let minimumFrames: Int
    private var buffers: [UnsafeMutablePointer<Float>]
    private var scratch: UnsafeMutablePointer<Float>
    private let history: UnsafeMutablePointer<Float>
    private let historyMusic: UnsafeMutablePointer<Double>
    private let historyRates: UnsafeMutablePointer<Double>
    private var musicalClock = 0.0
    private var playbackRate = 1.0
    private var captureMusicStart = 0.0, captureMusicElapsed = 0.0
    private var previousCaptureLeft: Float = 0, previousCaptureRight: Float = 0
    private let historyCapacity: Int
    private var historyIndex = 0
    private var historyCount = 0
    private let commands = LoopCommands()
    private let mute = Atomic<Int>(0)
    private let status = Atomic<UInt64>(0)
    private let generation = Atomic<Int>(0)
    private let fault = Atomic<Int>(0)
    private let published = (0..<4).map { _ in PublishedSlot() }
    private let waveforms = (0..<4).map { _ in AudioWaveform() }
    private let captureWaveform = AudioWaveform()
    private let snapshotRequest = Atomic<Bool>(false)
    /// Loop magnet: a take closed within `magnetTolerance` of the longest
    /// existing layer's period (or its double or half) takes that period
    /// exactly, and when it also started near that layer's period start it is
    /// pulled into phase with it. Always on.
    public static let magnetTolerance = 0.1
    /// The period a take snaps to, or nil when it is not close enough.
    public static func magnetLength(performed: Int, reference: Int) -> Int? {
        guard performed > 0, reference > 0 else { return nil }
        for factor in [1.0, 2.0, 0.5] {
            let target = Int((Double(reference)*factor).rounded())
            if abs(performed-target) <= Int(Double(target)*magnetTolerance) { return target }
        }
        return nil
    }
    private let snapshotReady = Atomic<Bool>(false)
    private var holdingSnapshot = false
    private var savedPositions = [Int](repeating:0,count:4)
    private var savedTailAges = [Int](repeating:0,count:4)
    private var lengths = [Int](repeating:0,count:4)
    private var positions = [Int](repeating:0,count:4)
    private var fractions = [Double](repeating:0,count:4)
    private var playbackRestarts = [Bool](repeating:true,count:4)
    private var pendingFraction = 0.0, pendingRestart = true
    private var occupied = 0
    private var isRunning = false
    private var recording = -1
    private var captured = 0
    private var captureElapsed = 0
    private var invalidCapture = false
    private var limitReached = false
    private var pendingSlot = -1
    private var pendingLength = 0
    private var pendingPosition = 0
    private var renderTime = 0.0
    private var muted = 0
    private var smoothGains: [Float] = [1,1,1,1]
    private let gainSmoothing: Float
    private var armed = -1
    private var armedAfterContact: UInt64 = 0
    private var observedContact: UInt64 = 0
    private var intentCapture = false
    private var commandsAfterSample = false
    private let tailCapacity: Int
    private var tailBuffers: [UnsafeMutablePointer<Float>]
    private var tailRenderers: [SynthLoopTail?] = [nil,nil,nil,nil,nil]
    private var tailGenerated = [Int](repeating:0,count:5)
    private var tailActive = [Bool](repeating:false,count:5)
    private var tailAges = [Int](repeating:0,count:4)
    private var pendingTailAge = 0
    /// Set before starting the render thread.
    public var performanceCapture: PerformanceCapture?
    private let touchMailboxes = (0..<12).map { _ in LoopTouchMailbox() }
    public func playbackTouch(track:Int,voice:Int) -> LoopPlaybackTouch? {
        guard (0..<4).contains(track),(0..<3).contains(voice) else { return nil }
        return touchMailboxes[track*3+voice].load()
    }
    private func clearPlaybackTouches(_ track:Int? = nil) {
        let range = track.map { ($0 * 3)..<($0 * 3 + 3) } ?? 0..<12
        for i in range where touchMailboxes[i].clear() {
            performanceCapture?.updateTouch(id: i + 3, note: 0, point: nil, attackRevision: 0)
        }
    }
    private func publishPlaybackTouches(slot:Int,bank:Int,position:Int,restart:Bool) {
        guard muted&(1<<slot) == 0, smoothGains[slot] > 0.001, let melodies, melodies.hasEvents(track:bank) else { clearPlaybackTouches(slot); return }
        let f = melodies.playbackFrame(track:bank)
        for voice in 0..<3 {
            let id = slot * 3 + voice
            let mailbox = touchMailboxes[id]
            let word = f.word(voice)
            let point = f.touch(voice)
            if mailbox.publish(word:word,point:point,restart:restart) {
                performanceCapture?.updateTouch(id:id + 3,note:melodies.renderedNote(track:bank,voice:voice),
                                                point:word & 128 == 0 ? nil : point,attackRevision:mailbox.renderedRevision)
            }
        }
    }
    public init(sampleRate: Double, maximumSeconds: Double = 40) {
        rate = sampleRate.isFinite ? max(1,min(192000,sampleRate)) : 48000
        gainSmoothing = Float(1-exp(-1/(rate*0.01)))
        capacity = max(1,Int((maximumSeconds.isFinite ? max(0.01,min(40,maximumSeconds)) : 40)*rate))
        minimumFrames = max(1,Int((SlotHold.minimumDuration*rate - 1e-8).rounded(.up)))
        tailCapacity = max(1,Int(rate*5))
        let tailCount = tailCapacity
        tailBuffers = (0..<5).map { _ in .allocate(capacity:tailCount*2) }
        for buffer in tailBuffers { buffer.initialize(repeating:0,count:tailCapacity*2) }
        let count = capacity
        buffers = (0..<4).map { _ in .allocate(capacity:count*2) }
        scratch = .allocate(capacity:count*2)
        historyCapacity = max(1,Int(rate*0.5))
        history = .allocate(capacity:historyCapacity*2)
        historyMusic = .allocate(capacity:historyCapacity)
        historyRates = .allocate(capacity:historyCapacity)
        historyMusic.initialize(repeating:0,count:historyCapacity)
        historyRates.initialize(repeating:1,count:historyCapacity)
        for buffer in buffers { buffer.initialize(repeating:0,count:count*2) }
        scratch.initialize(repeating:0,count:count*2)
        history.initialize(repeating:0,count:historyCapacity*2)
    }
    deinit { for buffer in buffers { buffer.deallocate() }; scratch.deallocate(); history.deallocate(); historyMusic.deallocate(); historyRates.deallocate(); for b in tailBuffers { b.deallocate() } }
    /// Engine stopped only. Shares historical DSP values, not rendered preview/loops.
    public func attachTailSource(_ renderer: SynthRenderer) {
        for i in 0..<5 { tailRenderers[i] = renderer.makeLoopTail() }
    }
    public func attachMelodicSource(_ renderer: SynthRenderer) {
        eventSource = renderer
        if melodies == nil { melodies = MelodicLoopBank(sampleRate:rate) }
    }
    public func armCapture(track: Int, atTime: Double? = nil, afterContact: UInt64 = 0) {
        if (0..<4).contains(track) { commands.send(9,track:track,time:atTime,contact:afterContact) }
    }
    public var armedTrack: Int { Int((status.load(ordering:.acquiring) >> 9) & 7)-1 }
    public func start() { commands.send(1) }
    public func stop() { commands.send(2) }
    public func beginCapture(track: Int, atTime: Double? = nil) {
        if (0..<4).contains(track) { commands.send(3,track:track,time:atTime) }
    }
    public func endCapture(track: Int, commit: Bool, atTime: Double? = nil) {
        if (0..<4).contains(track) { commands.send(commit ? 4 : 5,track:track,time:atTime) }
    }
    public func delete(track: Int) { if (0..<4).contains(track) { commands.send(6,track:track) } }
    public func setMuted(track: Int, muted: Bool) {
        guard (0..<4).contains(track) else { return }
        // The audio consumer orders mute with release. A later explicit mute
        // wins over automatic enabling of a successfully completed take.
        commands.send(muted ? 7 : 8,track:track)
    }
    /// A closed take may already sound from scratch while a snapshot owns its destination.
    public var pendingPlaybackTrack: Int { Int((status.load(ordering:.acquiring) >> 12) & 7)-1 }
    public var occupiedMask: Int { Int(status.load(ordering:.acquiring) & 15) }
    /// UI-owned targets; the audio thread smooths changes without locks or queues.
    public func setGain(track: Int, gain: Float) {
        guard (0..<4).contains(track), gain.isFinite else { return }
        let value = min(1,max(0,gain))
        let old = published[track].gain.exchange(value,ordering:.acquiringAndReleasing)
        if value != old { generation.wrappingAdd(1,ordering:.releasing) }
    }
    public func gain(track: Int) -> Float { (0..<4).contains(track) ? published[track].gain.load(ordering:.acquiring) : 0 }
    public var mutedMask: Int { mute.load(ordering:.acquiring) }
    public var running: Bool { status.load(ordering:.acquiring) & 16 != 0 }
    public var recordingTrack: Int { Int((status.load(ordering:.acquiring) >> 5) & 7)-1 }
    public var captureLimitReached: Bool { status.load(ordering:.acquiring) & 256 != 0 }
    public var revision: Int { generation.load(ordering:.acquiring) }
    public var failureRevision: Int { fault.load(ordering:.acquiring) }
    public func lengthFrames(track: Int) -> Int { (0..<4).contains(track) ? published[track].length.load(ordering:.acquiring) : 0 }
    public func positionFrames(track: Int) -> Int { (0..<4).contains(track) ? published[track].position.load(ordering:.acquiring) : 0 }
    public func waveform(track: Int) -> AudioWaveformSnapshot? { (0..<4).contains(track) ? waveforms[track].snapshot() : nil }
    public func liveWaveform() -> AudioWaveformSnapshot? { captureWaveform.snapshot() }
    private func publish() {
        status.store(UInt64(occupied) | (isRunning ? 16 : 0) | (UInt64(recording+1)<<5) | (limitReached ? 256 : 0) | (UInt64(armed+1)<<9) | (UInt64(pendingSlot+1)<<12),ordering:.releasing)
        for track in 0..<4 {
            published[track].length.store(lengths[track],ordering:.releasing)
            published[track].position.store(positions[track],ordering:.releasing)
        }
    }
    public func requestSnapshot() { snapshotRequest.store(true,ordering:.releasing) }
    public var snapshotAvailable: Bool { snapshotReady.load(ordering:.acquiring) }
    public func finishSnapshot() { snapshotRequest.store(false,ordering:.releasing) }

    public func prepareBuffer(atTime time: Double? = nil, liveContactRevision: UInt64 = 0, playbackRate: Double = 1) {
        self.playbackRate = playbackRate.isFinite ? min(2,max(0.5,playbackRate)) : 1
        commandsAfterSample = false
        observedContact = liveContactRevision
        if let time, time.isFinite { renderTime = time }
        if holdingSnapshot && !snapshotRequest.load(ordering:.acquiring) {
            holdingSnapshot = false; snapshotReady.store(false,ordering:.releasing)
            commitPending()
        }
        if commands.overflow.exchange(false,ordering:.acquiringAndReleasing) {
            commands.discard(); cancelCapture(); fault.wrappingAdd(1,ordering:.releasing)
        }
        muted = mute.load(ordering:.acquiring)
        consumeCommands(); startArmedCaptureIfNeeded()
        if !holdingSnapshot && snapshotRequest.load(ordering:.acquiring) && recording < 0 && pendingSlot < 0 && !tailActive.contains(true) && commands.peek() == nil {
            for i in 0..<4 { savedPositions[i] = positions[i]; savedTailAges[i] = tailAges[i] }
            holdingSnapshot = true; snapshotReady.store(true,ordering:.releasing)
        }
        if recording >= 0 { captureWaveform.publish() }
        publish()
    }
    private func consumeCommands() {
        while let command = commands.peek(), command.time <= renderTime+0.0000001 {
            // PCM readers own committed banks only. Input may still start and
            // stop scratch capture while those banks are copied.
            if holdingSnapshot && (command.code == 6 || ((command.code == 3 || command.code == 9) && pendingSlot >= 0)) { return }
            commands.pop()
            switch command.code {
            case 1:
                isRunning = occupied != 0 || pendingSlot >= 0
            case 2:
                cancelCapture(); isRunning = false; melodies?.stopPlayback(); clearPlaybackTouches()
            case 9:
                guard recording < 0, armed < 0, pendingSlot < 0 else { continue }
                armed = command.track; armedAfterContact = command.contact; intentCapture = true
                captured = 0; captureElapsed = 0; invalidCapture = false; limitReached = false
                captureWaveform.reset(); captureWaveform.publish()
            case 3:
                guard recording < 0, armed < 0, pendingSlot < 0 else { continue }
                intentCapture = false
                melodies?.beginCapture(); melodies?.cancelCapture()
                recording = command.track; captured = 0; captureElapsed = 0; invalidCapture = false; limitReached = false
                captureMusicStart = musicalClock; captureMusicElapsed = 0
                captureWaveform.reset()
                if command.time.isFinite {
                    let late = max(0,Int(((renderTime-command.time)*rate).rounded()))
                    if late > historyCount || late > capacity { invalidCapture = true; fault.wrappingAdd(1,ordering:.releasing) }
                    else {
                        if late > 0 { captureMusicStart = historyMusic[(historyIndex-late+historyCapacity)%historyCapacity] }
                        for offset in 0..<late {
                            let h = (historyIndex-late+offset+historyCapacity)%historyCapacity
                            appendCapture(left:history[h*2],right:history[h*2+1],increment:historyRates[h])
                        }
                    }
                }
                captureWaveform.publish()
            case 4,5:
                if armed == command.track { cancelCapture(); continue }
                guard recording == command.track else { continue }
                if command.code == 4 && !invalidCapture {
                    let tail = command.time.isFinite ? max(0,Int(((renderTime-command.time)*rate).rounded())) : 0
                    guard tail <= historyCount else { cancelCapture(); fault.wrappingAdd(1,ordering:.releasing); continue }
                    let endMusic = tail == 0 ? musicalClock : historyMusic[(historyIndex-tail+historyCapacity)%historyCapacity]
                    var performedFrames = max(0,Int((endMusic-captureMusicStart+1e-6).rounded(.down)))
                    let eventBacked = eventSource != nil && melodies?.capturedTakeHasEvents == true
                    // Loop magnet: snap the period to the anchor layer and pull
                    // the phase to its period start when both are close.
                    var magnetPosition = 0
                    if let anchor = (0..<4).filter({ occupied & (1 << $0) != 0 && $0 != recording && $0 != pendingSlot && lengths[$0] > 0 }).max(by:{ lengths[$0] < lengths[$1] }),
                       let snapped = Self.magnetLength(performed:performedFrames,reference:lengths[anchor]),
                       snapped <= capacity || eventBacked {
                        let reference = lengths[anchor]
                        if snapped > captured, snapped <= capacity {
                            for frame in captured..<snapped { scratch[frame*2] = 0; scratch[frame*2+1] = 0 }
                            captured = snapped
                        }
                        let started = ((positions[anchor]-performedFrames) % reference + reference) % reference
                        let shift = started <= reference/2 ? started : started-reference
                        if abs(shift) <= Int(Double(reference)*Self.magnetTolerance) {
                            magnetPosition = ((performedFrames+shift) % snapped + snapped) % snapped
                        }
                        performedFrames = snapped
                    }
                    // A release delivered late may still describe a valid take
                    // ending before the maximum. Audio after that timestamp is
                    // never part of the recording, even if it filled scratch.
                    if performedFrames <= capacity { trimCapture(to:performedFrames) }
                    melodies?.finishCapture(length:performedFrames)
                    let minimum = intentCapture ? max(1,Int(rate*0.02)) : minimumFrames
                    let takeFits = performedFrames <= capacity || eventBacked
                    let tailStarted = takeFits && performedFrames >= minimum
                        && (tailRenderers[4]?.begin(framesAgo:tail+(commandsAfterSample ? 1 : 0)) ?? true)
                    if !tailStarted && takeFits && performedFrames >= minimum {
                        fault.wrappingAdd(1,ordering:.releasing)
                    }
                    if tailStarted {
                        tailGenerated[4] = 0; tailActive[4] = tailRenderers[4] != nil; pendingTailAge = 0
                        limitReached = false
                        pendingLength = performedFrames
                        pendingSlot = recording; pendingPosition = magnetPosition; pendingFraction = 0; pendingRestart = true; recording = -1
                        setPlaybackMuted(track:pendingSlot,value:false)
                        isRunning = true; captureWaveform.publish()
                        if !holdingSnapshot { commitPending() }
                    } else { cancelCapture() }
                } else { cancelCapture() }
            case 6:
                if recording == command.track || armed == command.track { cancelCapture() }
                clearPlaybackTouches(command.track)
                melodies?.delete(track:command.track)
                occupied &= ~(1 << command.track); lengths[command.track] = 0; positions[command.track] = 0; fractions[command.track] = 0; playbackRestarts[command.track] = true
                tailGenerated[command.track] = 0; tailActive[command.track] = false; tailAges[command.track] = 0
                waveforms[command.track].reset(); waveforms[command.track].publish()
                generation.wrappingAdd(1,ordering:.releasing)
                if occupied == 0 { isRunning = false }
            case 7,8: setPlaybackMuted(track:command.track,value:command.code == 7)
            default: break
            }
            publish()
        }
    }
    private func startArmedCaptureIfNeeded() {
        guard armed >= 0, observedContact > armedAfterContact else { return }
        recording = armed; armed = -1; captured = 0; captureElapsed = 0
        captureMusicStart = musicalClock; captureMusicElapsed = 0
        melodies?.beginCapture()
        publish()
    }
    private func setPlaybackMuted(track: Int,value: Bool) {
        let next = value ? muted | (1 << track) : muted & ~(1 << track)
        guard next != muted else { return }
        muted = next; mute.store(next,ordering:.releasing)
        generation.wrappingAdd(1,ordering:.releasing)
    }
    /// At most two canonical samples per rendered frame (rate is 0.5...2).
    /// Event timestamps retain subframe musical time; PCM is resampled for legacy
    /// readers. The live renderer itself always runs at the hardware sample rate.
    private func appendCapture(left: Float, right: Float, increment: Double) {
        let before = captureMusicElapsed
        captureMusicElapsed += increment; captureElapsed += 1
        guard !invalidCapture else { return }
        if captureElapsed == 1 { previousCaptureLeft = left; previousCaptureRight = right }
        if let state = eventSource?.melodicFrame { melodies?.append(state,atFrame:before) }
        let end = Int((captureMusicElapsed+1e-6).rounded(.down))
        while captured < min(capacity,end) {
            let fraction = Float(min(1,max(0,(Double(captured+1)-before)/increment)))
            let l = fraction >= 1 ? left : fraction <= 0 ? previousCaptureLeft : previousCaptureLeft+(left-previousCaptureLeft)*fraction
            let r = fraction >= 1 ? right : fraction <= 0 ? previousCaptureRight : previousCaptureRight+(right-previousCaptureRight)*fraction
            scratch[captured*2] = l; scratch[captured*2+1] = r
            captured += 1; captureWaveform.append(left:l,right:r)
        }
        previousCaptureLeft = left; previousCaptureRight = right
        if end > capacity && eventSource == nil && !limitReached {
            limitReached = true; fault.wrappingAdd(1,ordering:.releasing); publish()
        }
    }
    private func trimCapture(to count: Int) {
        guard count < captured else { return }
        var peak: Float = 0
        if count > 0 {
            let width = captureWaveform.currentFramesPerBin
            let start = ((count-1)/width)*width
            for frame in start..<count { peak = max(peak,abs(scratch[frame*2]),abs(scratch[frame*2+1])) }
        }
        _ = captureWaveform.truncate(toRecordedFrames:count,lastBinPeak:peak)
        captured = count
    }
    private func cancelCapture() {
        // Scratch belongs to a completed take until the snapshot reader gives
        // its bank back. Stop/overflow may cancel input, never erase that take.
        guard pendingSlot < 0 else { return }
        melodies?.cancelCapture()
        recording = -1; armed = -1; captured = 0; captureElapsed = 0; invalidCapture = false; limitReached = false; pendingLength = 0
        captureWaveform.reset(); captureWaveform.publish()
    }
    private func commitPending() {
        guard pendingSlot >= 0 else { return }
        let slot = pendingSlot
        melodies?.commit(track:slot)
        let old = buffers[slot]; buffers[slot] = scratch; scratch = old
        lengths[slot] = pendingLength; positions[slot] = pendingPosition
        fractions[slot] = pendingFraction; playbackRestarts[slot] = pendingRestart
        tailBuffers.swapAt(slot,4); tailRenderers.swapAt(slot,4)
        tailGenerated.swapAt(slot,4); tailActive.swapAt(slot,4)
        tailGenerated[4] = 0; tailActive[4] = false
        tailAges[slot] = pendingTailAge
        occupied |= 1 << slot
        _ = waveforms[slot].copyCapture(from:captureWaveform); waveforms[slot].publish()
        pendingSlot = -1; captured = 0; pendingLength = 0
        generation.wrappingAdd(1,ordering:.releasing)
        publish()
    }
    @inline(__always) private func edgeGain(position: Int, length: Int) -> Float {
        Float(min(1,Double(min(position,length-1-position))/max(1,rate*0.003)))
    }
    private func renderTails() {
        for slot in 0..<5 where tailActive[slot] {
            guard let renderer = tailRenderers[slot] else { tailActive[slot] = false; continue }
            let p = tailGenerated[slot]
            let value = renderer.sample()
            // The bounded continuation has its own final 10ms fade; the period
            // and its end remain untouched and overlap this natural release.
            let gain = Float(min(1,Double(tailCapacity-1-p)/max(1,rate*0.01)))
            tailBuffers[slot][p*2] = value.0*gain; tailBuffers[slot][p*2+1] = value.1*gain
            tailGenerated[slot] += 1
            if tailGenerated[slot] == tailCapacity || renderer.finished {
                tailActive[slot] = false; generation.wrappingAdd(1,ordering:.releasing)
            }
        }
    }
    private func tailSample(slot: Int,position: Int,period: Int,age: Int) -> (Float,Float) {
        var l: Float = 0, r: Float = 0, offset = position
        while offset < tailGenerated[slot] && offset <= age {
            l += tailBuffers[slot][offset*2]; r += tailBuffers[slot][offset*2+1]
            offset += period
        }
        return (l,r)
    }
    private func playbackLength(_ slot:Int) -> Int {
        guard (0..<4).contains(slot) else { return 0 }
        return pendingSlot == slot ? pendingLength : lengths[slot]
    }
    /// Audio-thread only. Each instrument is one party, including its layers.
    public func nextPlaybackAttack() -> PlaybackAttack {
        guard isRunning, let melodies else { return .none }
        var best = PlaybackAttack.none, second = Int.max
        for slot in 0..<4 where muted & (1 << slot) == 0 {
            let bank = pendingSlot == slot ? 4 : slot
            let length = playbackLength(slot)
            guard length > 0 else { continue }
            let p = bank == 4 ? pendingPosition : positions[slot]
            let a = physicalAttack(melodies.nextAttack(track:bank,position:p,length:length),fraction:bank == 4 ? pendingFraction : fractions[slot])
            if a.frames < best.frames { second = best.frames; best = a }
            else if a.frames < second { second = a.frames }
        }
        // Nearby attacks in this same party remain as performed, even if they
        // were recorded into different layers.
        if second != Int.max { best.spacing = min(best.spacing,second-best.frames) }
        return best
    }
    private func physicalAttack(_ attack:PlaybackAttack,fraction:Double) -> PlaybackAttack {
        guard attack.frames != Int.max else { return .none }
        return .init(frames:max(0,Int(((Double(attack.frames)-fraction)/playbackRate).rounded(.up))),
                     spacing:max(0,Int((Double(attack.spacing)/playbackRate).rounded(.down))),canAdvance:attack.canAdvance)
    }
    private func interpolated(_ buffer:UnsafeMutablePointer<Float>,position:Int,length:Int,fraction:Double,channel:Int) -> Float {
        let a = buffer[position*2+channel], b = buffer[((position+1)%length)*2+channel]
        return a+(b-a)*Float(fraction)
    }
    public func advancePlaybackAttack() {
        guard let melodies else { return }
        let target = nextPlaybackAttack().frames
        guard target != Int.max else { return }
        for slot in 0..<4 where muted & (1 << slot) == 0 {
            let bank = pendingSlot == slot ? 4 : slot, length = playbackLength(slot)
            guard length > 0 else { continue }
            let p = bank == 4 ? pendingPosition : positions[slot]
            if physicalAttack(melodies.nextAttack(track:bank,position:p,length:length),fraction:bank == 4 ? pendingFraction : fractions[slot]).frames == target {
                melodies.advanceNextAttack(track:bank,position:p,length:length)
            }
        }
    }
    public func process(left: Float, right: Float) -> (Float,Float) {
        commandsAfterSample = true
        consumeCommands(); startArmedCaptureIfNeeded(); renderTails()
        let liveLeft = left.isFinite ? left : 0, liveRight = right.isFinite ? right : 0
        if recording >= 0 { appendCapture(left:liveLeft,right:liveRight,increment:playbackRate) }
        var l = liveLeft, r = liveRight
        for slot in 0..<4 { smoothGains[slot] += (published[slot].gain.load(ordering:.relaxed)-smoothGains[slot])*gainSmoothing }
        if isRunning {
            for slot in 0..<4 where lengths[slot] > 0 && slot != pendingSlot {
                let p = positions[slot]
                if let melodies, melodies.hasEvents(track:slot) {
                    let value = melodies.sample(track:slot,position:p,length:lengths[slot],harmony:playbackHarmony,tonic:playbackTonic,playbackRate:playbackRate)
                    if muted & (1 << slot) == 0 { l += value.0*smoothGains[slot]; r += value.1*smoothGains[slot] }
                } else if muted & (1 << slot) == 0 {
                    let natural = tailGenerated[slot] > 0
                    let gain: Float = natural ? 1 : edgeGain(position:p,length:lengths[slot])
                    let tail = tailSample(slot:slot,position:p,period:lengths[slot],age:tailAges[slot])
                    l += (interpolated(buffers[slot],position:p,length:lengths[slot],fraction:fractions[slot],channel:0)*gain+tail.0)*smoothGains[slot]; r += (interpolated(buffers[slot],position:p,length:lengths[slot],fraction:fractions[slot],channel:1)*gain+tail.1)*smoothGains[slot]
                }
                publishPlaybackTouches(slot:slot,bank:slot,position:p,restart:playbackRestarts[slot])
                let advanced = Double(p)+fractions[slot]+playbackRate
                let whole = Int(advanced)
                playbackRestarts[slot] = whole >= lengths[slot]
                positions[slot] = whole%lengths[slot]; fractions[slot] = advanced-Double(whole)
                tailAges[slot] = min(tailCapacity+lengths[slot],tailAges[slot]+max(0,whole-p))
                published[slot].position.store(positions[slot],ordering:.releasing)
            }
            if pendingSlot >= 0 && pendingLength > 0 {
                if let melodies, melodies.hasEvents(track:4) {
                    let value = melodies.sample(track:4,position:pendingPosition,length:pendingLength,harmony:playbackHarmony,tonic:playbackTonic,playbackRate:playbackRate)
                    if muted & (1 << pendingSlot) == 0 { l += value.0*smoothGains[pendingSlot]; r += value.1*smoothGains[pendingSlot] }
                } else if muted & (1 << pendingSlot) == 0 {
                    let gain: Float = tailGenerated[4] > 0 ? 1 : edgeGain(position:pendingPosition,length:pendingLength)
                    let tail = tailSample(slot:4,position:pendingPosition,period:pendingLength,age:pendingTailAge)
                    l += (interpolated(scratch,position:pendingPosition,length:pendingLength,fraction:pendingFraction,channel:0)*gain+tail.0)*smoothGains[pendingSlot]; r += (interpolated(scratch,position:pendingPosition,length:pendingLength,fraction:pendingFraction,channel:1)*gain+tail.1)*smoothGains[pendingSlot]
                }
                publishPlaybackTouches(slot:pendingSlot,bank:4,position:pendingPosition,restart:pendingRestart)
                let advanced = Double(pendingPosition)+pendingFraction+playbackRate
                let whole = Int(advanced)
                pendingRestart = whole >= pendingLength
                pendingTailAge = min(tailCapacity+pendingLength,pendingTailAge+max(0,whole-pendingPosition))
                pendingPosition = whole%pendingLength; pendingFraction = advanced-Double(whole)
            }
        }
        history[historyIndex*2] = liveLeft; history[historyIndex*2+1] = liveRight
        historyMusic[historyIndex] = musicalClock; historyRates[historyIndex] = playbackRate
        musicalClock += playbackRate
        historyIndex = (historyIndex+1)%historyCapacity; historyCount = min(historyCapacity,historyCount+1)
        renderTime += 1/rate
        return (l,r)
    }
    /// Only call after stopping the audio engine. Completed pending releases are
    /// retained; still-held/provisional captures are cancelled and never saved.
    public func suspend() {
        commandsAfterSample = false
        holdingSnapshot = false; snapshotRequest.store(false,ordering:.releasing); snapshotReady.store(false,ordering:.releasing)
        commitPending()
        if commands.overflow.exchange(false,ordering:.acquiringAndReleasing) {
            commands.discard(); fault.wrappingAdd(1,ordering:.releasing)
        } else {
            // End events already covered by rendered audio remain completed
            // even when suspension happens before the next hardware buffer.
            consumeCommands()
        }
        commands.discard(); cancelCapture(); isRunning = false; clearPlaybackTouches()
        // Engine is stopped: finish already committed continuations before disk save.
        while tailActive.contains(true) { renderTails() }
        historyCount = 0; historyIndex = 0
        melodies?.stopPlayback()
        publish()
    }
    /// Engine stopped OR snapshotAvailable. Position metadata was frozen at
    /// handoff while the actual playback clocks continue independently.
    public func snapshot() -> LoopSnapshot {
        LoopSnapshot(sampleRate:rate,muted:mutedMask,
                     layers:(0..<4).map { lengths[$0] > 0 && lengths[$0] <= capacity ? Data(bytes:buffers[$0],count:lengths[$0]*8) : Data() },
                     positions:(0..<4).map { holdingSnapshot ? savedPositions[$0] : positions[$0] },
                     tails:(0..<4).map { tailGenerated[$0] > 0 ? Data(bytes:tailBuffers[$0],count:tailGenerated[$0]*8) : Data() },
                     tailAges:(0..<4).map { holdingSnapshot ? savedTailAges[$0] : tailAges[$0] }, gains:(0..<4).map { gain(track:$0) }, melodies:melodies?.snapshot() ?? [nil,nil,nil,nil])
    }
    /// Read along with the snapshot while its handoff protects the banks.
    func rhythmRevisions() -> [UInt64] { melodies?.rhythmRevisions() ?? [] }

    /// The take revision rejects results for a replaced bank.
    func publishRhythm(_ repairs: [LoopRhythm.Repair?], revisions: [UInt64]) {
        for (track, revision) in revisions.enumerated() {
            melodies?.publishRhythm(repairs[track], revision: revision, track: track)
        }
    }

    /// Stopped engine only; validate the full candidate before modifying banks.
    @discardableResult public func restore(_ saved: LoopSnapshot) -> Bool {
        guard [2,3,4,5,6,7].contains(saved.version), saved.sampleRate.isFinite, (1...192000).contains(saved.sampleRate),
              saved.layers.count == 4, saved.positions.count == 4, saved.tails.count == 4, saved.tailAges.count == 4, saved.gains.count == 4,
              saved.gains.allSatisfy({ $0.isFinite && (0...1).contains($0) }), MelodicLoopBank.valid(saved.melodies) else { return false }
        var restored = [[Float]]()
        var targetLengths = [Int]()
        var restoredTails = [[Float]](); var targetTailLengths = [Int]()
        for slot in 0..<4 {
            let bytes = saved.layers[slot]
            guard bytes.count%8 == 0 else { return false }
            let sourceCount = bytes.count/8
            let eventCount = saved.melodies[slot].map { Int(($0.duration*saved.sampleRate).rounded()) } ?? 0
            if let melody = saved.melodies[slot], sourceCount > 0,
               abs(melody.duration-Double(sourceCount)/saved.sampleRate) > 1.1/saved.sampleRate { return false }
            let sourceLength = sourceCount > 0 ? sourceCount : eventCount
            let n = Int((Double(sourceLength)*rate/saved.sampleRate).rounded())
            guard n >= 0, (sourceCount == 0 || n <= capacity), (sourceLength == 0 || n > 0), saved.positions[slot] >= 0,
                  sourceLength == 0 ? saved.positions[slot] == 0 : saved.positions[slot] < sourceLength else { return false }
            let values = bytes.withUnsafeBytes { raw in (0..<sourceCount*2).map { raw.loadUnaligned(fromByteOffset:$0*4,as:Float.self) } }
            guard values.allSatisfy(\.isFinite) else { return false }
            let tailBytes = saved.tails[slot]
            guard tailBytes.count%8 == 0, sourceLength > 0 || tailBytes.isEmpty else { return false }
            let tn = Int((Double(tailBytes.count/8)*rate/saved.sampleRate).rounded())
            guard tn <= tailCapacity, saved.tailAges[slot] >= 0,
                  Double(saved.tailAges[slot]) <= saved.sampleRate*5+Double(sourceLength),
                  sourceLength > 0 || saved.tailAges[slot] == 0 else { return false }
            let tail = tailBytes.withUnsafeBytes { raw in (0..<tailBytes.count/4).map { raw.loadUnaligned(fromByteOffset:$0*4,as:Float.self) } }
            guard tail.allSatisfy(\.isFinite) else { return false }
            restoredTails.append(tail); targetTailLengths.append(tn)
            restored.append(values); targetLengths.append(n)
        }
        suspend(); occupied = 0
        if melodies == nil && saved.melodies.contains(where:{ $0 != nil }) { melodies = MelodicLoopBank(sampleRate:rate) }
        _ = melodies?.restore(saved.melodies)
        for slot in 0..<4 {
            let source = restored[slot], n = targetLengths[slot]
            lengths[slot] = n; positions[slot] = n == 0 ? 0 : min(n-1,Int((Double(saved.positions[slot])*rate/saved.sampleRate).rounded()))
            fractions[slot] = 0; playbackRestarts[slot] = true
            waveforms[slot].reset()
            published[slot].gain.store(saved.gains[slot],ordering:.releasing); smoothGains[slot] = saved.gains[slot]
            for frame in 0..<(source.isEmpty ? 0 : n) {
                let p = Double(frame)*saved.sampleRate/rate
                let i = min(source.count/2-1,Int(p)), j = min(source.count/2-1,i+1)
                for c in 0..<2 { buffers[slot][frame*2+c] = source[i*2+c]+(source[j*2+c]-source[i*2+c])*Float(p-Double(i)) }
                waveforms[slot].append(left:buffers[slot][frame*2],right:buffers[slot][frame*2+1])
            }
            let tail = restoredTails[slot], tn = targetTailLengths[slot]
            tailGenerated[slot] = tn; tailActive[slot] = false
            tailAges[slot] = min(tailCapacity+n,Int((Double(saved.tailAges[slot])*rate/saved.sampleRate).rounded()))
            for frame in 0..<tn {
                let p = Double(frame)*saved.sampleRate/rate
                let i = min(tail.count/2-1,Int(p)), j = min(tail.count/2-1,i+1)
                for c in 0..<2 { tailBuffers[slot][frame*2+c] = tail[i*2+c]+(tail[j*2+c]-tail[i*2+c])*Float(p-Double(i)) }
            }
            if n > 0 { occupied |= 1 << slot }
            waveforms[slot].publish()
        }
        mute.store(saved.muted & 15,ordering:.releasing); muted = saved.muted & 15
        publish(); return true
    }
}
