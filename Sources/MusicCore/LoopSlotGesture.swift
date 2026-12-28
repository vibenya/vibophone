import Foundation

/// Direct manipulation for a loop ring.
///
/// A short tap arms the ring, or closes a loop that is already arming or
/// recording; there is no hold-to-record path left. Complete stationary taps are
/// passed to `LoopTapArbiter`, where two prompt taps delete. Horizontal movement toggles mute on release,
/// vertical movement is volume. The axis locks once, and returning towards the
/// origin disarms a swipe without invalidating the contact.
public struct LoopSlotGesture {
    public struct Feedback: Equatable, Sendable {
        public let offset: Double
        public let gain: Double?
        public let recognized: Bool
        /// One-shot signal for an interactive arrival at a volume limit.
        public let volumeBoundaryImpact: Bool
        public init(offset: Double, gain: Double? = nil, recognized: Bool, volumeBoundaryImpact: Bool = false) {
            self.offset = offset; self.gain = gain; self.recognized = recognized
            self.volumeBoundaryImpact = volumeBoundaryImpact
        }
    }
    public static let axisDistance = 14.0
    public static let muteDistance = 48.0
    public static let flickDistance = 24.0
    public static let flickVelocity = 360.0
    public static let gainTravel = 80.0
    private enum Axis { case horizontal, vertical, invalid }
    private var axis: Axis?
    private var start: Double?
    private var lastTime = 0.0
    private var lastX = 0.0
    private var lastY = 0.0
    private var lowerArmed = false
    private var upperArmed = false
    private static let boundaryHysteresis = 0.05
    private var velocity = 0.0
    private var velocityTime = 0.0
    private var initialGain = 1.0
    public private(set) var feedback: Feedback?
    public var active: Bool { start != nil }
    /// True while the contact is still a stationary tap candidate.
    public var pressing: Bool { active && axis == nil }
    public init() {}
    @discardableResult public mutating func begin(at time: Double, gain: Double = 1) -> Bool {
        guard !active, time.isFinite else { return false }
        start = time; lastTime = time; lastX = 0; lastY = 0; velocity = 0; velocityTime = time
        initialGain = gain.isFinite ? min(1,max(0,gain)) : 1
        lowerArmed = initialGain > 0; upperArmed = initialGain < 1
        axis = nil; feedback = nil
        return true
    }
    public mutating func move(dx: Double, dy: Double, at time: Double, inside: Bool = true) {
        guard active, axis != .invalid else { return }
        guard dx.isFinite, dy.isFinite, time.isFinite, time >= lastTime else { axis = .invalid; feedback = nil; return }
        if time > lastTime && dx != lastX {
            velocity = time-lastTime <= 0.12 ? (dx-lastX)/(time-lastTime) : 0
            velocityTime = time
        }
        if axis == nil, hypot(dx,dy) >= Self.axisDistance {
            if abs(dx) >= abs(dy)*1.2 { axis = .horizontal }
            else if abs(dy) >= abs(dx)*1.2 { axis = .vertical }
            else { axis = .invalid }
            if axis != nil { feedback = nil }
        }
        switch axis {
        case .horizontal:
            let recognized = abs(dx) >= Self.muteDistance ||
                (abs(dx) >= Self.flickDistance && abs(velocity) >= Self.flickVelocity && velocity*dx > 0 && time-velocityTime <= 0.12)
            feedback = Feedback(offset: dx, recognized: recognized)
        case .vertical:
            let gain = min(1,max(0,initialGain-dy/Self.gainTravel))
            if gain >= Self.boundaryHysteresis { lowerArmed = true }
            if gain <= 1-Self.boundaryHysteresis { upperArmed = true }
            var impact = false
            if gain <= 0, dy > lastY, lowerArmed { impact = true; lowerArmed = false }
            if gain >= 1, dy < lastY, upperArmed { impact = true; upperArmed = false }
            feedback = Feedback(offset: 0, gain: gain, recognized: false, volumeBoundaryImpact: impact)
        default: break
        }
        lastTime = time; lastX = dx; lastY = dy
    }
    public mutating func end(at time: Double, inside: Bool = true) -> SlotHold.Release {
        guard start != nil else { return .none }
        defer { start = nil; feedback = nil; axis = nil }
        guard time.isFinite, time >= lastTime else { return .cancel }
        if axis == .horizontal { return feedback?.recognized == true ? .mute : .cancel }
        guard axis == nil, inside else { return .cancel }
        return .select
    }
    public mutating func cancel() -> SlotHold.Release {
        guard active else { return .none }
        start = nil; axis = nil; feedback = nil
        return .cancel
    }
}

/// Immediate single-tap feedback keeps recording responsive; a second complete
/// tap within the system-sized window supersedes it as deletion. No delayed work
/// is scheduled, so cancellation and stale callbacks cannot start a later take.
public struct LoopTapArbiter: Sendable {
    public enum Action: Equatable, Sendable { case single, double, ignored }
    public static let interval = 0.34
    private var previous: Double?
    private var lastCallback = -Double.infinity
    public init() {}
    public mutating func tap(at time: Double) -> Action {
        guard time.isFinite, time >= lastCallback else { return .ignored }
        lastCallback = time
        if let previous, time-previous <= Self.interval {
            self.previous = nil
            return .double
        }
        previous = time
        return .single
    }
    public mutating func cancelSequence() { previous = nil }
}
