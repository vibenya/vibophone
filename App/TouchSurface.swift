import SwiftUI
import UIKit

struct TouchSurface: UIViewRepresentable {
    @ObservedObject var model: InstrumentModel
    var enabled: Bool
    func makeUIView(context: Context) -> PlayingSurface {
        let view = PlayingSurface()
        view.onBegin = { [weak model] slot, point in model?.begin(slot: slot, point: point) }
        view.onMove = { [weak model] slot, point in model?.move(slot: slot, point: point) }
        view.onEnd = { [weak model] slot, point, cancelled in model?.end(slot: slot, point: point, cancelled: cancelled) }
        return view
    }
    func updateUIView(_ view: PlayingSurface, context: Context) {
        view.accessibilityValue = model.surfaceValue
        view.accessibilityHint = model.phase == .tutorial ? model.cueLabel
            : "Move up or down for scale steps, or sideways for semitones. Tap a visible note again to repeat its pitch."
        view.accessibilityLabel = "Playing surface"
        if view.bounds.width > 0 {
            model.surfaceSize = .init(width:view.bounds.width,height:view.bounds.height)
        }
        view.maximumTouches = 3
        if !enabled { view.cancelTouches() }
        view.isUserInteractionEnabled = enabled
    }
}

final class PlayingSurface: UIView {
    struct Contact {
        let slot: Int
        var last: CGPoint
    }
    private var contacts: [ObjectIdentifier: Contact] = [:]
    var maximumTouches = 3
    var onBegin: ((Int, SurfacePoint) -> Void)?
    var onMove: ((Int, SurfacePoint) -> Void)?
    var onEnd: ((Int, SurfacePoint, Bool) -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityIdentifier = "instrument.surface"
        accessibilityLabel = "Playing surface"
        accessibilityHint = "Move up or down for scale steps, or sideways for semitones. Tap a visible note again to repeat its pitch."
        accessibilityTraits = [.allowsDirectInteraction]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func normalized(_ point: CGPoint) -> SurfacePoint {
        SurfacePoint(min(1, max(0, point.x / max(1, bounds.width))), min(1, max(0, point.y / max(1, bounds.height))))
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp == $1.timestamp ? $0.location(in:self).x < $1.location(in:self).x : $0.timestamp < $1.timestamp }) {
            let occupied = Set(contacts.values.map(\.slot))
            guard let slot = (0..<maximumTouches).first(where: { !occupied.contains($0) }) else { continue }
            let point = touch.location(in: self)
            contacts[ObjectIdentifier(touch)] = Contact(slot:slot,last:point)
            onBegin?(slot, normalized(point))
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            guard var contact = contacts[id] else { continue }
            let point = touch.location(in: self)
            onMove?(contact.slot, normalized(point))
            contact.last = point
            contacts[id] = contact
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, cancelled: false)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finish(touches, cancelled: true)
    }
    private func finish(_ touches: Set<UITouch>, cancelled: Bool) {
        for touch in touches.sorted(by: {
            if $0.timestamp == $1.timestamp { return (contacts[ObjectIdentifier($0)]?.slot ?? 0) < (contacts[ObjectIdentifier($1)]?.slot ?? 0) }
            return $0.timestamp < $1.timestamp
        }) {
            guard let contact = contacts.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            let point = touch.location(in:self)
            onEnd?(contact.slot, normalized(point), cancelled)
        }
    }
    func cancelTouches() {
        let old = contacts
        contacts.removeAll()
        for contact in old.values {
            onEnd?(contact.slot, normalized(contact.last), true)
        }
    }
}
