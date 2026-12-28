import Foundation

/// A causal, deterministic pitch interpreter. Coordinates are centred surface points,
/// not normalized coordinates. The latest action guides new notes; visible remembered notes take precedence.
public struct RuleFingering: Sendable {
    public struct Configuration: Codable, Equatable, Sendable {
        public var memoryDuration: Double = 1.2
        public var memoryNoteCount: Int = 10
        public var memoryFadeDuration: Double = 10
        public var repeatRadius: Double = 28
        public var dragThreshold: Double = 32
        public var degreeDistance: Double = 64
        public var semitoneDistance: Double = 54
        public var verticalBias: Double = 0.65
        public init() {}
        public var clamped: Self {
            var c = self
            func safe(_ n: Double, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
                n.isFinite ? min(range.upperBound,max(range.lowerBound,n)) : fallback
            }
            c.memoryNoteCount = min(10,max(0,memoryNoteCount))
            c.memoryDuration = safe(memoryDuration,1.2,0.15...5)
            c.memoryFadeDuration = safe(memoryFadeDuration,10,1...60)
            c.repeatRadius = safe(repeatRadius,28,12...60)
            c.dragThreshold = safe(dragThreshold,32,16...80)
            c.degreeDistance = safe(degreeDistance,64,32...140)
            c.semitoneDistance = safe(semitoneDistance,54,28...140)
            c.verticalBias = safe(verticalBias,0.65,0.25...2)
            return c
        }
        public var valid: Bool { self == clamped }
        private enum CodingKeys: String, CodingKey {
            case memoryDuration, memoryNoteCount, memoryFadeDuration, repeatRadius, dragThreshold, degreeDistance, semitoneDistance, verticalBias
        }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy:CodingKeys.self)
            memoryNoteCount = try c.decodeIfPresent(Int.self,forKey:.memoryNoteCount) ?? 10
            memoryFadeDuration = try c.decodeIfPresent(Double.self,forKey:.memoryFadeDuration) ?? 10
            memoryDuration = try c.decodeIfPresent(Double.self,forKey:.memoryDuration) ?? 1.2
            repeatRadius = try c.decodeIfPresent(Double.self,forKey:.repeatRadius) ?? 28
            dragThreshold = try c.decodeIfPresent(Double.self,forKey:.dragThreshold) ?? 32
            degreeDistance = try c.decodeIfPresent(Double.self,forKey:.degreeDistance) ?? 64
            semitoneDistance = try c.decodeIfPresent(Double.self,forKey:.semitoneDistance) ?? 54
            verticalBias = try c.decodeIfPresent(Double.self,forKey:.verticalBias) ?? 0.65
            self = clamped
        }
    }
    public struct Contact: Codable, Equatable, Sendable {
        public let point: SurfacePoint
        public let note: Int
    }
    public enum State: String, Codable, Sendable { case beginning, holding, memory, phrase, paused }
    public enum Rule: String, Codable, Sendable { case initial, resume, repeatNote, scaleStep, chromatic, rangeLimit, phraseStart, patternReturn }
    public struct Candidate: Codable, Equatable, Sendable {
        public let note: Int
        /// Nil marks the selected candidate. Reasons describe constraints, not probabilities.
        public let rejection: String?
    }
    public struct Decision: Codable, Identifiable, Equatable, Sendable {
        public let id: Int
        public let point: SurfacePoint
        public let note: Int
        public let previousNote: Int?
        public let time: Double
        public let rule: Rule
        public let explanation: String
        public let candidates: [Candidate]
    }
    public struct RememberedNote: Identifiable, Equatable, Sendable {
        public var id: Int { note }
        public let note: Int
        public let point: SurfacePoint
        public let time: Double
        public let opacity: Double
        /// Source contact for joining the visual accent to its recall ring.
        public let contactID: Int?
        public init(note: Int, point: SurfacePoint, time: Double, opacity: Double, contactID: Int? = nil) {
            self.note = note
            self.point = point
            self.time = time
            self.opacity = opacity
            self.contactID = contactID
        }
    }
    private var memoryBoundary: Double?
    /// Largest permitted remembered target centre in centred surface coordinates.
    /// Sound and relative pitch remain available below this boundary.
    public var memoryMaxY: Double? {
        get { memoryBoundary }
        set {
            memoryBoundary = newValue.flatMap { $0.isFinite ? $0 : nil }
            remembered = remembered.filter { canRemember($0.point) }
            let retained = Set(remembered.map(\.note))
            rememberedTimes = rememberedTimes.filter { retained.contains($0.key) }
            rememberedOwners = rememberedOwners.filter { retained.contains($0.key) }
        }
    }
    private func canRemember(_ point: SurfacePoint) -> Bool {
        memoryBoundary.map { point.y <= $0 } ?? true
    }
    private var remembered: [Contact] = []
    private var rememberedTimes: [Int:Double] = [:]
    private var rememberedOwners: [Int:Int] = [:]
    // A held gesture owns one moving mark. Only its endpoint enters released
    // history, so glissando pitches do not masquerade as separate attacks.
    private var heldMemories: [Int:Contact] = [:]
    private var heldMemoryTimes: [Int:Double] = [:]
    private var slidingSlots: Set<Int> = []
    private var fadeDuration: Double { settings.memoryNoteCount == 0 ? settings.memoryDuration : settings.memoryFadeDuration }
    /// At most N distinct targets, all fading after release. Zero selects the
    /// legacy short, time-only mode. Held fingers remain visible and playable.
    /// The renderer and hit test use this exact same set.
    public func memories(at time: Double) -> [RememberedNote] {
        guard time.isFinite else { return [] }
        var result = remembered.compactMap { contact -> RememberedNote? in
            guard canRemember(contact.point), let played = rememberedTimes[contact.note], time >= played else { return nil }
            let opacity = max(0,1-(time-played)/fadeDuration)
            guard opacity > 0 else { return nil }
            return RememberedNote(note:contact.note,point:contact.point,time:played,opacity:opacity,
                                  contactID:rememberedOwners[contact.note])
        }
        for slot in active.keys.sorted(by: { (heldOrder[$0] ?? 0) < (heldOrder[$1] ?? 0) }) {
            guard let contact = heldMemories[slot], canRemember(contact.point),
                  canRemember(heldPositions[slot] ?? contact.point),
                  let played = heldMemoryTimes[slot], time >= played else { continue }
            result.removeAll { $0.note == contact.note || distance($0.point,contact.point) < 1 }
            result.append(RememberedNote(note:contact.note,point:contact.point,time:played,opacity:1,contactID:slot))
        }
        if settings.memoryNoteCount > 0 {
            let retained = Set(result.suffix(settings.memoryNoteCount).map(\.note))
            let held = Set(active.values.map(\.note))
            result.removeAll { !retained.contains($0.note) && !held.contains($0.note) }
        }
        return result
    }
    private func recalled(at point: SurfacePoint, time: Double) -> RememberedNote? {
        let held = active.keys.sorted { (heldOrder[$0] ?? 0) > (heldOrder[$1] ?? 0) }.compactMap { slot -> RememberedNote? in
            guard let contact = active[slot] else { return nil }
            let position = heldPositions[slot] ?? contact.point
            guard canRemember(position) else { return nil }
            return RememberedNote(note:contact.note,point:position,time:lastTime,opacity:1)
        }
        return (held+memories(at:time).reversed()).filter { distance(point,$0.point) <= settings.repeatRadius }.min {
            let a = distance(point,$0.point), b = distance(point,$1.point)
            return abs(a-b) > 0.000001 ? a < b : $0.time > $1.time
        }
    }
    private struct Anchor: Sendable {
        var contact: Contact
        var owner: Int?
        var time: Double
    }
    private var settings: Configuration
    public var configuration: Configuration {
        get { settings }
        set { settings = newValue.clamped }
    }
    public private(set) var active: [Int:Contact] = [:]
    private var heldOrder: [Int:Int] = [:]
    private var heldPositions: [Int:SurfacePoint] = [:]
    private var anchor: Anchor?
    private var phrase = FingeringPhrase()
    private var phraseTonic = 60
    public var phraseNumber: Int { phrase.number }
    private var lastNote: Int?
    private var serial = 0
    private var lastTime = -Double.infinity
    private var groupTime = -Double.infinity
    private var groupAnchor: Contact?
    private var groupLastNote: Int?
    private var groupSlots: Set<Int> = []
    public init(configuration: Configuration = .init()) { settings = configuration.clamped }

    public func state(at time: Double) -> State {
        if !active.isEmpty { return .holding }
        if !memories(at:time).isEmpty { return .memory }
        if lastNote == nil { return .beginning }
        return phrase.boundary(at:time,active:false,tonic:phraseTonic) == nil ? .phrase : .paused
    }
    public mutating func reset() {
        let boundary = memoryBoundary
        self = Self(configuration:settings)
        memoryBoundary = boundary
    }

    public mutating func begin(slot: Int, at point: SurfacePoint, time: Double,
                               tonic: Int, mode: MusicalMode, surface: SurfaceSize = .init(width:390,height:650)) -> Decision? {
        guard valid(slot:slot,point:point,time:time), active[slot] == nil, surface.valid else { return nil }
        let tonic = min(88,max(24,tonic))
        let recalled = recalled(at:point,time:time)
        let overlapping = !active.isEmpty
        let boundary = phrase.boundary(at:time,active:overlapping,tonic:tonic)
        let starting = phrase.number == 0 || boundary != nil
        if starting {
            phrase.start(); anchor = nil; groupSlots = []; lastNote = nil
        }
        phraseTonic = tonic
        let repeatStart = phrase.repeatStart(at:point,time:time,radius:settings.repeatRadius,overlapping:overlapping)
        // Freeze the pre-chord anchor causally, without waiting before sounding the
        // first contact. Subsequent overlapping attacks use the same snapshot.
        if groupSlots.isEmpty || time-groupTime > 0.04 {
            groupTime = time
            groupAnchor = anchor?.contact
            groupLastNote = lastNote
            groupSlots = []
        }
        let result: (Int, Rule, String)
        if let recalled {
            result = (recalled.note,.repeatNote,"Visible note recalled: remembered pitch takes priority")
        } else if let note = repeatStart {
            result = (bounded(note,tonic:tonic),.patternReturn,"Pattern repeat: confirmed cycle start resets accumulated drift")
        } else if let base = groupAnchor {
            if distance(point,base.point) <= settings.repeatRadius {
                result = (base.note,.repeatNote,"Repeat: touch inside the last note of the current phrase")
            } else {
                result = relative(to:base,at:point,tonic:tonic,mode:mode)
            }
        } else {
            result = (FingeringOrigin.note(at:point,surface:surface,tonic:tonic,mode:mode),
                      boundary == nil ? .initial : .phraseStart,
                      boundary.map { $0+": first note from the studied touch region" } ?? "First note from the studied touch region")
        }
        groupSlots.insert(slot)
        let decision = commit(slot:slot,point:point,time:time,note:result.0,rule:result.1,
                              explanation:result.2,previous:groupAnchor?.note ?? groupLastNote,rememberAt:recalled?.point)
        if result.1 == .patternReturn || (starting && recalled != nil) { groupAnchor = active[slot] }
        phrase.attack(at:point,time:time,note:decision.note,tonic:tonic,overlapping:overlapping)
        return decision
    }
    public mutating func move(slot: Int, at point: SurfacePoint, time: Double,
                              tonic: Int, mode: MusicalMode) -> Decision? {
        guard valid(slot:slot,point:point,time:time), let base = active[slot] else { return nil }
        lastTime = time
        heldPositions[slot] = point
        if slidingSlots.contains(slot) { heldMemories[slot] = Contact(point:point,note:base.note) }
        guard distance(point,base.point) >= settings.dragThreshold else { return nil }
        let tonic = min(88,max(24,tonic))
        let result = relative(to:base,at:point,tonic:tonic,mode:mode)
        // Jitter and a clamped range edge must not creep the origin or renew memory.
        guard result.0 != base.note else { return nil }
        slidingSlots.insert(slot)
        phrase.invalidatePattern() // A tap-only template cannot explain an intervening glissando.
        phrase.pitch(result.0,tonic:tonic)
        return commit(slot:slot,point:point,time:time,note:result.0,rule:result.1,
                      explanation:result.2,previous:base.note)
    }
    public mutating func end(slot: Int, at point: SurfacePoint? = nil, time: Double, cancelled: Bool = false) {
        guard time.isFinite, time >= lastTime, let released = active.removeValue(forKey:slot) else { return }
        lastTime = time
        // Release commits one endpoint, never the intermediate pitches of a slide.
        var saved = heldMemories.removeValue(forKey:slot) ?? released
        let endpoint = point.flatMap { valid(slot:slot,point:$0,time:time) ? $0 : nil }
            ?? heldPositions[slot] ?? released.point
        if slidingSlots.contains(slot) { saved = Contact(point:endpoint,note:released.note) }
        heldMemoryTimes.removeValue(forKey:slot)
        slidingSlots.remove(slot)
        // A tap can cross the boundary without changing pitch. Never preserve its
        // original anchor or refresh an earlier target when released below the controls.
        if canRemember(endpoint) { remember(saved,at:time,owner:slot) }
        heldOrder.removeValue(forKey:slot)
        heldPositions.removeValue(forKey:slot)
        groupSlots.remove(slot)
        phrase.release(at:time,allReleased:active.isEmpty)
        guard anchor?.owner == slot else { return }
        if cancelled {
            if let survivor = heldOrder.max(by: { $0.value < $1.value })?.key,
               let contact = active[survivor] {
                anchor = Anchor(contact:contact,owner:survivor,time:time)
                lastNote = contact.note
                phrase.pitch(contact.note,tonic:phraseTonic)
            } else { anchor = nil }
        } else {
            anchor?.owner = nil
            anchor?.time = time
        }
    }

    private func valid(slot: Int, point: SurfacePoint, time: Double) -> Bool {
        slot >= 0 && slot < 1024 && point.x.isFinite && point.y.isFinite &&
        abs(point.x) <= 10000 && abs(point.y) <= 10000 && time.isFinite && time >= 0 && time >= lastTime
    }
    private func bounded(_ note: Int, tonic: Int) -> Int { min(tonic+12,max(tonic,note)) }
    private func clamp(_ note: Int) -> Int { min(100,max(24,note)) }
    private func distance(_ a: SurfacePoint, _ b: SurfacePoint) -> Double { hypot(a.x-b.x,a.y-b.y) }
    private func step(from note: Int, count: Int, tonic: Int, mode: MusicalMode) -> Int {
        let direction = count >= 0 ? 1 : -1
        var result = note
        for _ in 0..<min(76,abs(count)) {
            repeat { result += direction }
            while (24...100).contains(result) && !mode.intervals.contains(((result-clamp(tonic))%12+12)%12)
            result = clamp(result)
        }
        return result
    }
    private func relative(to base: Contact, at point: SurfacePoint, tonic: Int,
                          mode: MusicalMode) -> (Int, Rule, String) {
        let dx = point.x-base.point.x, up = base.point.y-point.y
        let vertical = abs(up) >= abs(dx)*settings.verticalBias
        let displacement = vertical ? up : dx
        let spacing = vertical ? settings.degreeDistance : settings.semitoneDistance
        let count = max(1,Int((abs(displacement)/spacing).rounded())) * (displacement >= 0 ? 1 : -1)
        let proposed = vertical ? step(from:base.note,count:count,tonic:tonic,mode:mode) : clamp(base.note+count)
        let note = bounded(proposed,tonic:tonic)
        if proposed != note || note == base.note { return (note,.rangeLimit,"Selected octave boundary: pitch stays between the lower and upper tonic") }
        return (note,vertical ? .scaleStep : .chromatic,
                vertical ? "Vertical movement: scale degrees follow the direction of movement" : "Lateral movement: chromatic semitones follow the direction of movement")
    }
    private mutating func remember(_ contact: Contact, at time: Double, owner: Int) {
        guard canRemember(contact.point) else { return }
        remembered = remembered.filter {
            !(time-(rememberedTimes[$0.note] ?? -.infinity) >= fadeDuration ||
            $0.note == contact.note || distance($0.point,contact.point) < 1)
        }
        remembered.append(contact)
        rememberedTimes[contact.note] = time
        rememberedOwners[contact.note] = owner
        if settings.memoryNoteCount > 0 { remembered = Array(remembered.suffix(settings.memoryNoteCount)) }
        let retained = Set(remembered.map(\.note))
        rememberedTimes = rememberedTimes.filter { retained.contains($0.key) }
        rememberedOwners = rememberedOwners.filter { retained.contains($0.key) }
    }
    private mutating func commit(slot: Int, point: SurfacePoint, time: Double, note: Int,
                                 rule: Rule, explanation: String, previous: Int?, rememberAt: SurfacePoint? = nil) -> Decision {
        serial += 1
        let contact = Contact(point:point,note:note)
        active[slot] = contact
        heldPositions[slot] = point
        heldOrder[slot] = serial
        anchor = Anchor(contact:contact,owner:slot,time:time)
        lastNote = note
        lastTime = time
        heldMemories[slot] = Contact(point:rememberAt ?? point,note:note)
        heldMemoryTimes[slot] = time
        var candidates = [Candidate(note:note,rejection:nil)]
        if let previous, previous != note {
            candidates.append(Candidate(note:previous,rejection:"Repeat excluded: intentional movement away from the anchor"))
        }
        return Decision(id:serial,point:point,note:note,previousNote:previous,time:time,
                        rule:rule,explanation:explanation,candidates:candidates)
    }
}
