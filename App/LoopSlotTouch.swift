import SwiftUI
import UIKit

/// Native touch ownership keeps the thumb out of the playing surface. A drag
/// recognizer/long-press recognizer would delay the tap or cancel other fingers.
struct LoopSlotTouch: UIViewRepresentable {
    let slot: Int
    let enabled: Bool
    let value: String
    var gain: Double = 1
    /// Only an occupied ring can be deleted, so an empty one shows no progress.
    var deletable: Bool = false
    var onGain: (Int, Double) -> Void = { _, _ in }
    var onManipulation: (Int, LoopSlotGesture.Feedback?) -> Void = { _, _ in }
    let onDown: (Int) -> Void
    /// One tap: arm the ring, or close the loop it is already capturing.
    let onTap: (Int) -> Void
    var onDelete: (Int) -> Void = { _ in }
    var onDoubleTap: (Int) -> Void = { _ in }
    var onMute: (Int) -> Void = { _ in }

    private func bind(_ view: SlotTouchTarget) {
        view.gain = gain
        view.deletable = deletable
        view.onGain = { onGain(slot, $0) }
        view.onManipulation = { onManipulation(slot, $0) }
        view.onDown = { onDown(slot) }
        view.onTap = { onTap(slot) }
        view.onDelete = { onDelete(slot) }
        view.onDoubleTap = { onDoubleTap(slot) }
        view.onMute = { onMute(slot) }
    }
    func makeUIView(context: Context) -> SlotTouchTarget {
        let view = SlotTouchTarget()
        bind(view)
        view.accessibilityIdentifier = "layer.\(slot)"
        view.accessibilityLabel = slot == 4 ? "Harmony loop" : "Layer \(slot+1)"
        if slot == 4 {
            view.accessibilityHint = "Tap to arm recording; the first chord starts it, and the next tap closes the loop. Double-tap to delete the harmony loop. Swipe left or right to mute or unmute. Drag up or down to adjust volume."
        }
        return view
    }
    func updateUIView(_ view: SlotTouchTarget, context: Context) {
        // SwiftUI may replace callback captures without replacing this contact.
        bind(view)
        view.accessibilityValue = value
        if !enabled { view.cancelContact() }
        view.isUserInteractionEnabled = enabled
    }
    static func dismantleUIView(_ view: SlotTouchTarget, coordinator: ()) { view.cancelContact() }
}

final class SlotTouchTarget: UIView {
    private var contact: ObjectIdentifier?
    private var hold = LoopSlotGesture()
    private var taps = LoopTapArbiter()
    var gain = 1.0
    var deletable = false
    private var startGain = 1.0
    var onGain: ((Double) -> Void)?
    var onManipulation: ((LoopSlotGesture.Feedback?) -> Void)?
    private let haptic = UISelectionFeedbackGenerator()
    private let volumeBoundaryHaptic = UIImpactFeedbackGenerator(style: .medium)
    private var ready = false
    private var shownManipulation: LoopSlotGesture.Feedback?
    private var touchdown = CGPoint.zero
    private var lastSampleTime = 0.0
    var onDown: (() -> Void)?
    var onTap: (() -> Void)?
    var onDelete: (() -> Void)?
    var onDoubleTap: (() -> Void)?
    var onMute: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
        isAccessibilityElement = true
        accessibilityTraits = [.button, .adjustable]
        accessibilityHint = "Tap to arm recording; the first new note starts it, and the next tap closes the loop. Without new notes, the existing loop is kept. Double-tap to delete the layer. Swipe left or right to mute or unmute. Drag up or down to adjust volume."
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: "Arm recording or close loop", target: self, selector: #selector(accessibilityTap)),
            UIAccessibilityCustomAction(name: "Delete layer", target: self, selector: #selector(accessibilityDelete)),
            UIAccessibilityCustomAction(name: "Mute or unmute layer", target: self, selector: #selector(accessibilityMute))
        ]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard contact == nil,
              let touch = touches.min(by: { $0.timestamp < $1.timestamp }),
              hold.begin(at: touch.timestamp, gain: gain) else { return }
        contact = ObjectIdentifier(touch)
        startGain = gain; ready = false; haptic.prepare(); volumeBoundaryHaptic.prepare()
        touchdown = touch.location(in: self); lastSampleTime = touch.timestamp
        showManipulation(nil)
        onDown?()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first(where: { ObjectIdentifier($0) == contact }) else { return }
        trackMovement(touch, event: event)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first(where: { ObjectIdentifier($0) == contact }) else { return }
        // Final location also matters when UIKit coalesces the last move.
        trackMovement(touch, event: event)
        let endedGain = hold.feedback?.gain
        let outcome = hold.end(at: touch.timestamp, inside: bounds.insetBy(dx: -12, dy: -12).contains(touch.location(in: self)))
        if let endedGain { onGain?(endedGain) }
        contact = nil
        showManipulation(nil)
        switch outcome {
        case .select:
            switch taps.tap(at:touch.timestamp) {
            case .single: onTap?()
            case .double: onDoubleTap?()
            case .ignored: break
            }
        case .mute: taps.cancelSequence(); onMute?()
        default: taps.cancelSequence()
        }
    }
    private func trackMovement(_ touch: UITouch, event: UIEvent?) {
        // Replay observed coalesced movement before the terminal touch so quick
        // flick velocity and a return/cancellation survive event batching.
        if let samples = event?.coalescedTouches(for: touch) {
            for sample in samples.sorted(by: { $0.timestamp < $1.timestamp }) where sample.timestamp < touch.timestamp { trackSample(sample) }
        }
        trackSample(touch)
    }
    private func trackSample(_ touch: UITouch) {
        // Some coalesced batches repeat a previously delivered sample.
        guard hold.active, touch.timestamp >= lastSampleTime else { return }
        lastSampleTime = touch.timestamp
        let point = touch.location(in: self)
        hold.move(dx: Double(point.x-touchdown.x), dy: Double(point.y-touchdown.y), at: touch.timestamp,
                  inside: bounds.insetBy(dx: -12, dy: -12).contains(point))
        let feedback = hold.feedback
        if let value = feedback?.gain { onGain?(value) }
        if feedback?.volumeBoundaryImpact == true {
            volumeBoundaryHaptic.impactOccurred()
            volumeBoundaryHaptic.prepare()
        }
        if feedback?.recognized == true && !ready { haptic.selectionChanged() }
        ready = feedback?.recognized == true
        showManipulation(feedback)
    }
    private func showManipulation(_ feedback: LoopSlotGesture.Feedback?) {
        guard shownManipulation != feedback else { return }
        shownManipulation = feedback
        onManipulation?(feedback)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if touches.contains(where: { ObjectIdentifier($0) == contact }) { cancelContact() }
    }
    func cancelContact() {
        if hold.feedback?.gain != nil { onGain?(startGain) }
        _ = hold.cancel()
        taps.cancelSequence()
        contact = nil
        showManipulation(nil)
    }
    override func accessibilityIncrement() { onGain?(min(1,gain+0.1)) }
    override func accessibilityDecrement() { onGain?(max(0,gain-0.1)) }
    override func accessibilityActivate() -> Bool { onTap?(); return true }
    @objc fileprivate func accessibilityTap() -> Bool {
        guard !hold.active else { return false }
        onDown?(); onTap?(); return true
    }
    @objc fileprivate func accessibilityDelete() -> Bool {
        guard !hold.active, contact == nil else { return false }
        onDelete?(); return true
    }
    @objc fileprivate func accessibilityMute() -> Bool {
        guard !hold.active, contact == nil else { return false }
        onMute?(); return true
    }
}
