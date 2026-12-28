import Foundation

/// Causal hypotheses, not a score follower. No audio buffering or generated notes.
/// Rest uses the performer's recent onset spacing; repetition requires two complete
/// spatial/rhythmic cycles before the following cycle can correct accumulated drift.
struct FingeringPhrase: Sendable {
    struct Attack: Sendable { let point: SurfacePoint; let time: Double; let note: Int }
    private var attacks: [Attack] = []
    private var intervals: [Double] = []
    private var lastOnset: Double?
    private var allUp: Double?
    private var template: [Attack] = []
    private var templateIndex = 0
    private var cycleGap = 0.0
    private(set) var number = 0
    private var hasExcursion = false
    private var lastPitch: Int?

    var beat: Double {
        let sorted = intervals.sorted()
        return sorted.isEmpty ? 0.5 : sorted[sorted.count/2]
    }
    func boundary(at time: Double, active: Bool, tonic: Int) -> String? {
        guard !active, let allUp, time >= allUp else { return nil }
        let cadence = hasExcursion && lastPitch.map { ($0-tonic)%12 == 0 } == true
        let threshold = max(0.6,beat * (cadence ? 1.5 : 3))
        guard time-allUp >= threshold else { return nil }
        return cadence ? "Остановка после возвращения к тонике" : "Пауза длиннее трёх последних шагов ритма"
    }
    mutating func start() {
        number += 1; attacks = []; intervals = []; lastOnset = nil; allUp = nil
        template = []; templateIndex = 0; hasExcursion = false; lastPitch = nil
    }
    mutating func release(at time: Double, allReleased: Bool) {
        if allReleased { allUp = time }
    }
    mutating func invalidatePattern() { attacks = []; template = [] }
    mutating func pitch(_ note: Int, tonic: Int) {
        hasExcursion = hasExcursion || note != tonic
        lastPitch = note
    }
    mutating func repeatStart(at point: SurfacePoint, time: Double, radius: Double, overlapping: Bool) -> Int? {
        // Polyphonic order is not a melody: don't learn a cycle from chord contacts.
        guard !overlapping else { attacks = []; template = []; lastOnset = nil; return nil }
        func near(_ a: SurfacePoint, _ b: SurfacePoint) -> Bool { hypot(a.x-b.x,a.y-b.y) <= radius }
        func rhythm(_ a: Double, _ b: Double) -> Bool { a >= 0.08 && b >= 0.08 && abs(a-b) <= max(a,b)*0.30 }
        if !template.isEmpty, let last = attacks.last {
            let expectedGap = templateIndex == 0 ? cycleGap : template[templateIndex].time-template[templateIndex-1].time
            if near(point,template[templateIndex].point), rhythm(time-last.time,expectedGap) {
                let result = templateIndex == 0 ? template[0].note : nil
                if result != nil { number += 1 }
                templateIndex = (templateIndex+1)%template.count
                return result
            }
            template = []
        }
        guard attacks.count >= 6 else { return nil }
        for length in 3...min(8,attacks.count/2) {
            let a = Array(attacks.suffix(2*length).prefix(length))
            let b = Array(attacks.suffix(length))
            guard near(point,a[0].point), near(point,b[0].point),
                  a.contains(where:{ !near($0.point,a[0].point) }) else { continue }
            var match = true
            for i in 0..<length {
                let gapA = (i+1 < length ? a[i+1].time : b[0].time)-a[i].time
                let gapB = (i+1 < length ? b[i+1].time : time)-b[i].time
                if !near(a[i].point,b[i].point) || !rhythm(gapA,gapB) { match = false; break }
            }
            if match {
                number += 1
                template = a; templateIndex = 1; cycleGap = b[0].time-a[length-1].time
                return a[0].note
            }
        }
        return nil
    }
    mutating func attack(at point: SurfacePoint, time: Double, note: Int, tonic: Int, overlapping: Bool) {
        if !overlapping {
            if let lastOnset {
                let interval = time-lastOnset
                if interval >= 0.08 { intervals.append(interval); intervals = Array(intervals.suffix(8)) }
            }
            lastOnset = time
            attacks.append(.init(point:point,time:time,note:note)); attacks = Array(attacks.suffix(16))
        }
        allUp = nil
        pitch(note,tonic:tonic)
    }
}
