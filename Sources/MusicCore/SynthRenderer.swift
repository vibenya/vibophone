import Foundation
import Synchronization

/// UI owns the writers; the audio thread reads fixed atomic mailboxes.
fileprivate final class VoiceControls: @unchecked Sendable {
    let note = Atomic<UInt64>(0)
    let touch = Atomic<UInt64>(UInt64.max)
    let touchSequence = Atomic<UInt64>(0)
    func publish(_ word:UInt64,point:SurfacePoint?) {
        let seq = touchSequence.load(ordering:.sequentiallyConsistent)
        touchSequence.store(seq &+ 1,ordering:.sequentiallyConsistent)
        touch.store(Self.pack(point),ordering:.sequentiallyConsistent)
        note.store(word,ordering:.sequentiallyConsistent)
        touchSequence.store(seq &+ 2,ordering:.sequentiallyConsistent)
    }
    static func pack(_ p:SurfacePoint?) -> UInt64 {
        guard let p,p.valid else { return .max }
        return UInt64((p.x*65535).rounded()) | (UInt64((p.y*65535).rounded())<<16)
    }
    static func unpack(_ v:UInt64) -> SurfacePoint? {
        v == .max ? nil : SurfacePoint(Double(v&65535)/65535,Double((v>>16)&65535)/65535)
    }
    let bend = Atomic<UInt64>(Double(0).bitPattern)
    let expression = Atomic<UInt64>(Double(0.45).bitPattern)
    var revision: UInt64 = 0
    var contactRevision: UInt64 = 0
}
public final class AudioControls: @unchecked Sendable {
    fileprivate let synthPatch = SynthPatchMailbox()
    public func setSynthPatch(_ patch: SynthPatch) { synthPatch.store(patch) }
    fileprivate let running = Atomic<Bool>(false)
    fileprivate let configuration = Atomic<UInt64>(0)
    fileprivate let voices = [VoiceControls(), VoiceControls(), VoiceControls()]
    private var contactCounter: UInt64 = 0
    public var contactRevision: UInt64 { contactCounter } // UI writer only
    public init() { configure(timbre: 350) }
    public func setPlaying(_ value: Bool) {
        if !value { allNotesOff() }
        running.store(value, ordering: .releasing)
    }
    /// Legacy filter colour, 0...1000. The app keeps it at the neutral 350.
    public func configure(timbre: Int) {
        configuration.store(UInt64(min(1000, max(0, timbre))), ordering: .releasing)
    }
    public func noteOn(_ midi: Int, velocity: Double = 0.8, voice: Int = 0, newContact: Bool = false, point: SurfacePoint? = nil) {
        guard voices.indices.contains(voice) else { return }
        let channel = voices[voice]
        channel.revision = (channel.revision &+ 1) & 0xFFFFFF
        if newContact { contactCounter &+= 1; channel.contactRevision = contactCounter }
        let note = UInt64(min(100, max(24, midi)))
        let gain = UInt64(min(1, max(0.1, velocity)) * 127)
        channel.bend.store(Double(0).bitPattern, ordering: .releasing)
        channel.publish(((channel.contactRevision & 0xFFFFFF) << 40) | (channel.revision << 16) | (gain << 8) | 128 | note,point:point)
    }
    /// Legato: revise the pitch of a note this contact already owns. The note
    /// identity, contact and velocity are untouched, so the voice glides instead
    /// of restarting its amplitude and filter attack, and the latched harmony of
    /// the sounding note stays its own.
    public func legatoNote(_ midi: Int, voice: Int = 0) {
        guard voices.indices.contains(voice) else { return }
        let channel = voices[voice]
        let current = channel.note.load(ordering: .relaxed)
        guard current & 128 != 0 else { return }
        let note = UInt64(min(100, max(24, midi)))
        guard current & 127 != note else { return }
        channel.note.store((current & ~UInt64(127)) | note, ordering: .releasing)
    }
    public func touchPosition(_ point:SurfacePoint,voice:Int) {
        guard voices.indices.contains(voice), point.valid else { return }
        voices[voice].touch.store(VoiceControls.pack(point),ordering:.sequentiallyConsistent)
    }
    public func noteOff(voice: Int = 0) {
        guard voices.indices.contains(voice) else { return }
        let channel = voices[voice]
        channel.note.store(channel.note.load(ordering: .relaxed) & ~UInt64(128), ordering: .releasing)
    }
    public func allNotesOff() { for i in voices.indices { noteOff(voice: i) } }
    public func bend(_ semitones: Double, voice: Int = 0) {
        guard voices.indices.contains(voice) else { return }
        voices[voice].bend.store(min(2, max(-2, semitones)).bitPattern, ordering: .releasing)
    }
    public func expression(_ value: Double, voice: Int) {
        guard voices.indices.contains(voice) else { return }
        voices[voice].expression.store(min(1, max(0, value)).bitPattern, ordering: .releasing)
    }
}

public final class SynthRenderer {
    private let sampleRate: Double
    private let controls: AudioControls
    public private(set) var liveContactRevision: UInt64 = 0
    public private(set) var melodicFrame = MelodicFrame()
    /// A live note owns the harmony chosen at its note-on. These latches are
    /// audio-thread state: a note identity is recorded on the buffer that first
    /// carries it, and resolved on the first rendered frame, where the truly
    /// current chord is known. A later harmony change never edits a held note.
    private var voiceTranspose = [Int](repeating:0,count:3)
    private var voiceIdentity = [UInt64](repeating:UInt64.max,count:3)
    private var pendingLatch = 0
    private var loopHistory: SynthLoopHistory?
    private var preparationState = SynthFrameState()
    private var preparationFrame: Int64 = -1
    /// Engine stopped only. Allocation occurs here, never at a release boundary.
    func makeLoopTail() -> SynthLoopTail {
        if loopHistory == nil { loopHistory = SynthLoopHistory(capacity:Int(sampleRate*0.70)+2) }
        return SynthLoopTail(source:self,history:loopHistory!,rate:sampleRate)
    }
    func loopBoundaryState() -> SynthFrameState {
        preparationFrame == loopHistory?.count ? preparationState : loopFrameState()
    }
    func loopFrameState() -> SynthFrameState {
        SynthFrameState(first:voices[0],second:voices[1],third:voices[2],parameters:parameters,
                        lfoPhase:lfoPhase,echoAmount:echoAmount,master:master)
    }
    private let tau = Double.pi * 2
    private var playing = false
    private var colour = 0.35
    private var master = 0.0
    private var voices = [VintageVoice(), VintageVoice(), VintageVoice()]
    private var patch = SynthPatch()
    private var parameters = SynthCoefficients()
    private var lfoPhase = 0.0
    private var echoAmount = 0.18
    public private(set) var rightSample: Float = 0
    private var delay: [Double]
    private var delayIndex = 0
    private var rightDelay: [Double]
    private var rightDelayIndex = 0
    private var delayResetRemaining = 0
    private var rightDelayResetRemaining = 0

    public init(sampleRate: Double, controls: AudioControls) {
        self.sampleRate = max(8000, sampleRate)
        self.controls = controls
        delay = [Double](repeating: 0, count: Int(max(8000, sampleRate) * 0.115))
        rightDelay = [Double](repeating: 0, count: Int(max(8000, sampleRate) * 0.173))
    }
    public func prepareBuffer() {
        if let history = loopHistory, preparationFrame != history.count { preparationState = loopFrameState(); preparationFrame = history.count }
        playing = controls.running.load(ordering: .acquiring)
        colour = Double(controls.configuration.load(ordering: .acquiring) & 1023) / 1000
        patch = controls.synthPatch.load(fallback: patch)
        parameters.update(patch, rate: sampleRate, colour: colour)
        melodicFrame.patch = patch; melodicFrame.bassPatch = nil
        for i in 0..<3 {
            let v = controls.voices[i]
            var word = melodicFrame.word(i), point = melodicFrame.touch(i)
            for _ in 0..<2 {
                let before = v.touchSequence.load(ordering:.sequentiallyConsistent)
                if before&1 != 0 { continue }
                let candidate = v.note.load(ordering:.sequentiallyConsistent)
                let position = v.touch.load(ordering:.sequentiallyConsistent)
                guard before == v.touchSequence.load(ordering:.sequentiallyConsistent) else { continue }
                word = candidate; point = VoiceControls.unpack(position); break
            }
            switch i { case 0: melodicFrame.touch0 = point; case 1: melodicFrame.touch1 = point; default: melodicFrame.touch2 = point }
            let expression = Double(bitPattern:v.expression.load(ordering:.acquiring))
            let bend = Double(bitPattern:v.bend.load(ordering:.acquiring))
            let capturedWord = playing ? word : word & ~UInt64(128)
            switch i {
            case 0: melodicFrame.first = capturedWord; melodicFrame.expression0 = expression; melodicFrame.bend0 = bend
            case 1: melodicFrame.second = capturedWord; melodicFrame.expression1 = expression; melodicFrame.bend1 = bend
            default: melodicFrame.third = capturedWord; melodicFrame.expression2 = expression; melodicFrame.bend2 = bend
            }
            let contact = word >> 40
            let delta = (contact &- (liveContactRevision & 0xFFFFFF)) & 0xFFFFFF
            if playing && word & 128 != 0 && delta > 0 && delta < 0x800000 { liveContactRevision &+= delta }
            markLatch(i,word:word)
            voices[i].update(noteWord: word, bend: harmonyBend(i,word:word,bend:bend),
                             expression: expression, playing: playing)
        }
    }
    /// A fresh note identity waits for its first rendered frame; a note-off keeps
    /// the harmony it was released under, so continuations stay in tune.
    @inline(__always) private func markLatch(_ i: Int, word: UInt64) {
        let identity = word >> 16
        guard identity != voiceIdentity[i] else { return }
        voiceIdentity[i] = identity
        pendingLatch |= 1 << i
    }
    @inline(__always) private func harmonyBend(_ i: Int, word: UInt64, bend: Double) -> Double {
        let midi = Int(word & 127)
        let mapped = midi + voiceTranspose[i]
        return min(100,max(24,Double(mapped)+bend))-Double(midi)
    }
    /// What this renderer actually sounds for a voice under its latched harmony.
    /// Touch pitch is unbent; the latched semitone offset is applied in audio.
    public func latchedNote(voice: Int) -> Int {
        guard (0..<3).contains(voice) else { return 0 }
        let midi = Int(melodicFrame.word(voice) & 127)
        return min(100,max(24,midi + voiceTranspose[voice]))
    }
    /// Audio thread only. Called once per rendered frame. Notes waiting to be
    /// latched take this chord; sounding notes are left exactly as they are.
    public func setHarmony(_ chord: HarmonyChord?, tonic: Int = 60) {
        melodicFrame.harmonyTonic = (tonic % 12 + 12) % 12
        guard pendingLatch != 0 else { return }
        for i in 0..<3 where pendingLatch & (1 << i) != 0 {
            voiceTranspose[i] = chord?.melodyShift(from:tonic) ?? 0
            let word = melodicFrame.word(i)
            voices[i].update(noteWord:word,bend:harmonyBend(i,word:word,bend:melodicFrame.bend(i)),
                             expression:melodicFrame.expression(i),playing:playing)
        }
        pendingLatch = 0
    }
    /// Event playback follows the same ownership rule: an event that continues
    /// across a chord boundary keeps its pitch; the next event takes the new one.
    func prepareRecordedFrame(_ state:MelodicFrame,harmony:HarmonyChord?,tonic:Int = 60) {
        playing = true
        melodicFrame = state; patch = state.patch
        parameters.update(patch,rate:sampleRate,colour:0.35)
        for i in 0..<3 {
            markLatch(i,word:state.word(i))
            if pendingLatch & (1 << i) != 0 { voiceTranspose[i] = harmony?.melodyShift(from:state.harmonyTonic ?? tonic) ?? 0 }
            let word = state.word(i)
            voices[i].update(noteWord:word,bend:harmonyBend(i,word:word,bend:state.bend(i)),
                             expression:state.expression(i),playing:playing)
        }
        pendingLatch = 0
    }
    func releaseRecordedPlayback() { for i in 0..<3 { voices[i].releaseForLoopTail() } }
    func resetRecordedPlayback() {
        for i in 0..<3 { voices[i] = VintageVoice(); voiceTranspose[i] = 0; voiceIdentity[i] = UInt64.max }
        pendingLatch = 0
        // Lazy clear: each stale slot reads as zero until replaced once. O(1)
        // reset even for a 20 ms loop, with no generation counter overflow.
        delayResetRemaining = delay.count; rightDelayResetRemaining = rightDelay.count
        delayIndex = 0; rightDelayIndex = 0; master = 0
        playing = true
    }
    public func sample() -> Float {
        loopHistory?.begin(loopBoundaryState())
        master += ((playing ? 1.0 : 0.0) - master) * 0.008
        if !playing && master < 0.00001 { master = 0; rightSample = 0; loopHistory?.end(left:0,right:0); return 0 }
        lfoPhase += parameters.lfoStep
        if lfoPhase >= tau { lfoPhase -= tau }
        let lfo = sin(lfoPhase)
        echoAmount += (patch.echo - echoAmount) * 0.003
        var leadSignal = 0.0
        var rightLead = 0.0
        var echoSend = 0.0, rightEchoSend = 0.0
        for i in 0..<3 {
            let voice = voices[i].sample(rate: sampleRate, parameters: parameters, lfo: lfo)
            let pan = Double(i - 1) * 0.18
            leadSignal += voice * (1 - pan)
            rightLead += voice * (1 + pan)
            echoSend += voice*(1-pan); rightEchoSend += voice*(1+pan)
        }
        let echo = delayResetRemaining > 0 ? 0 : delay[delayIndex]
        if delayResetRemaining > 0 { delayResetRemaining -= 1 }
        delay[delayIndex] = echoSend + echo * 0.18
        delayIndex = (delayIndex + 1) % delay.count
        let rightEcho = rightDelayResetRemaining > 0 ? 0 : rightDelay[rightDelayIndex]
        if rightDelayResetRemaining > 0 { rightDelayResetRemaining -= 1 }
        rightDelay[rightDelayIndex] = rightEchoSend + rightEcho * 0.12
        rightDelayIndex = (rightDelayIndex + 1) % rightDelay.count
        loopHistory?.end(left:delay[(delayIndex+delay.count-1)%delay.count],right:rightDelay[(rightDelayIndex+rightDelay.count-1)%rightDelay.count])
        let mix = leadSignal + echo * echoAmount * 0.6
        rightSample = Float(tanh((rightLead + rightEcho * echoAmount * 0.6) * 1.15) * 0.85 * master)
        return Float(tanh(mix * 1.15) * 0.85 * master)
    }
}
