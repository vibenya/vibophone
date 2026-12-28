import Foundation

/// Value-only DSP checkpoint. No arrays or shared mutable voice storage.
struct SynthFrameState {
    var first = VintageVoice(), second = VintageVoice(), third = VintageVoice()
    var parameters = SynthCoefficients()
    var lfoPhase = 0.0, echoAmount = 0.0, master = 0.0
}

/// Audio-thread-only bounded history. Delay writes are retained long enough for
/// a late release plus one complete delay line, not copied at release time.
final class SynthLoopHistory {
    let capacity: Int
    private let states: UnsafeMutablePointer<SynthFrameState>
    private let echoes: UnsafeMutablePointer<Double>
    var count: Int64 = 0
    init(capacity: Int) {
        self.capacity = capacity
        states = .allocate(capacity:capacity); echoes = .allocate(capacity:capacity*2)
        states.initialize(repeating:SynthFrameState(),count:capacity)
        echoes.initialize(repeating:0,count:capacity*2)
    }
    deinit { states.deinitialize(count:capacity); states.deallocate(); echoes.deallocate() }
    func begin(_ state: SynthFrameState) { states[Int(count%Int64(capacity))] = state }
    func end(left: Double,right: Double) {
        let index = Int(count%Int64(capacity))*2
        echoes[index] = left; echoes[index+1] = right; count += 1
    }
    func state(at frame: Int64) -> SynthFrameState? {
        guard frame >= 0, frame < count, count-frame <= Int64(capacity) else { return nil }
        return states[Int(frame%Int64(capacity))]
    }
    func echo(at frame: Int64, channel: Int) -> Double {
        guard frame >= 0, frame < count, count-frame <= Int64(capacity) else { return 0 }
        return echoes[Int(frame%Int64(capacity))*2+channel]
    }
}

/// A preallocated independent release renderer. Its initial delay reads come
/// only from pre-boundary history; after one delay cycle it reads its own writes.
/// Future live notes and patch edits cannot enter this renderer.
final class SynthLoopTail {
    private let source: SynthRenderer
    private let history: SynthLoopHistory
    private let rate: Double
    private let leftCount: Int, rightCount: Int
    private let leftDelay: UnsafeMutablePointer<Double>, rightDelay: UnsafeMutablePointer<Double>
    private var state = SynthFrameState()
    private var start: Int64 = 0
    private var age = 0
    private var silentFrames = 0
    var finished: Bool {
        silentFrames >= Int(rate*0.19) && age >= Int(rate*0.2)
            && state.first.loopTailEnvelopeIsQuiet && state.second.loopTailEnvelopeIsQuiet && state.third.loopTailEnvelopeIsQuiet
    }
    init(source: SynthRenderer,history: SynthLoopHistory,rate: Double) {
        self.source = source; self.history = history; self.rate = rate
        leftCount = Int(rate*0.115); rightCount = Int(rate*0.173)
        leftDelay = .allocate(capacity:leftCount); rightDelay = .allocate(capacity:rightCount)
        leftDelay.initialize(repeating:0,count:leftCount); rightDelay.initialize(repeating:0,count:rightCount)
    }
    deinit { leftDelay.deallocate(); rightDelay.deallocate() }
    func begin(framesAgo: Int) -> Bool {
        start = history.count-Int64(framesAgo)
        if framesAgo == 0 { state = source.loopBoundaryState() }
        else {
            guard let saved = history.state(at:start) else { return false }
            state = saved
        }
        // At most 0.5s late: leave enough history for both initial delay lines.
        guard framesAgo <= Int(rate*0.5)+1, start >= 0 else { return false }
        state.first.releaseForLoopTail(); state.second.releaseForLoopTail(); state.third.releaseForLoopTail()
        age = 0; silentFrames = 0
        return true
    }
    func sample() -> (Float,Float) {
        state.master += (1-state.master)*0.008
        state.lfoPhase += state.parameters.lfoStep
        if state.lfoPhase >= 2 * .pi { state.lfoPhase -= 2 * .pi }
        let lfo = sin(state.lfoPhase)
        state.echoAmount += (state.parameters.patch.echo-state.echoAmount)*0.003
        let a = state.first.sample(rate:rate,parameters:state.parameters,lfo:lfo)
        let b = state.second.sample(rate:rate,parameters:state.parameters,lfo:lfo)
        let c = state.third.sample(rate:rate,parameters:state.parameters,lfo:lfo)
        let left = a*1.18+b+c*0.82, right = a*0.82+b+c*1.18
        let li = age%leftCount, ri = age%rightCount
        let echo = age < leftCount ? history.echo(at:start+Int64(age-leftCount),channel:0) : leftDelay[li]
        let rightEcho = age < rightCount ? history.echo(at:start+Int64(age-rightCount),channel:1) : rightDelay[ri]
        leftDelay[li] = a*1.18+b+c*0.82+echo*0.18; rightDelay[ri] = a*0.82+b+c*1.18+rightEcho*0.12
        age += 1
        let output = (Float(tanh((left+echo*state.echoAmount*0.6)*1.15)*0.85*state.master),
                      Float(tanh((right+rightEcho*state.echoAmount*0.6)*1.15)*0.85*state.master))
        if max(abs(output.0),abs(output.1)) < 0.00001 { silentFrames += 1 } else { silentFrames = 0 }
        return output
    }
}
