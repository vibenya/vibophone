import CoreGraphics
import CoreText
import Foundation

/// The y-down, normalized touch field is shared by the instrument and replay.
enum PerformanceRenderer {
    private static let ink = CGColor(red: 0.034, green: 0.041, blue: 0.05, alpha: 1)
    private static let record = CGColor(red: 1, green: 0.36, blue: 0.27, alpha: 1)

    static func draw(marks: [PerformanceMotion.Mark], memory: [PerformanceScene.Memory] = [],
                     in context: CGContext, surface: CGRect, contactRadius: Double = 28.0 / 390) {
        guard !surface.isEmpty else { return }
        let scale = surface.width / 390
        let radius = contactRadius * surface.width
        let heads = marks.filter { $0.kind == .head && $0.opacity > 0 }
        let coincidentDistance = max(1.5, radius * 0.16)
        func distance(_ a: SurfacePoint, _ b: SurfacePoint) -> Double {
            hypot((a.x - b.x) * surface.width, (a.y - b.y) * surface.height)
        }

        // Assign each recall target to one contact, never to every nearby head.
        // IDs are reused, so identity also requires spatial correspondence.
        // Old captures have no ID: use a tight same-note live-contact fallback.
        var memoryForHead: [Int: Int] = [:]
        var ownedMemory: Set<Int> = []
        for (memoryIndex, remembered) in memory.enumerated() {
            let candidates = heads.indices.filter { index in
                guard memoryForHead[index] == nil else { return false }
                let head = heads[index]
                if let contactID = remembered.contactID {
                    return head.id == contactID && distance(head.point, remembered.point) <= remembered.radius * surface.width + 1
                }
                return (0..<3).contains(head.id) && head.note == remembered.note
                    && distance(head.point, remembered.point) < coincidentDistance
            }
            let owner = candidates.max { lhs, rhs in
                if heads[lhs].held != heads[rhs].held { return !heads[lhs].held }
                return heads[lhs].seed < heads[rhs].seed
            }
            if let owner {
                memoryForHead[owner] = memoryIndex
                ownedMemory.insert(memoryIndex)
            }
        }

        context.saveGState()
        context.clip(to: surface)
        for (index, remembered) in memory.enumerated() where !ownedMemory.contains(index) {
            circle(in: context, center: point(remembered.point, in: surface),
                   radius: remembered.radius * surface.width, color: color(note: remembered.note),
                   opacity: remembered.opacity * 0.34, lineWidth: 0.75 * scale)
        }
        var traces: [SurfacePoint] = []
        for mark in marks.reversed() where mark.kind == .trail && mark.opacity > 0.04 {
            guard traces.count < 12 else { break }
            guard !heads.contains(where: { distance($0.point, mark.point) < radius }),
                  !memory.contains(where: { distance($0.point, mark.point) < coincidentDistance }),
                  !traces.contains(where: { distance($0, mark.point) < radius }) else { continue }
            traces.append(mark.point)
            circle(in: context, center: point(mark.point, in: surface), radius: radius,
                   color: color(note: mark.note), opacity: mark.opacity * 0.23, lineWidth: 0.65 * scale)
        }
        // Released contacts are below held fingers; separate held fingers are
        // always drawn independently, even when their circles intersect.
        let ordered = heads.indices.sorted {
            if heads[$0].held != heads[$1].held { return !heads[$0].held }
            return heads[$0].seed < heads[$1].seed
        }
        for index in ordered {
            let mark = heads[index]
            if !mark.held && memoryForHead[index] == nil && heads.contains(where: {
                $0.id == mark.id && $0.seed > mark.seed
                    && distance($0.point, mark.point) < coincidentDistance
            }) { continue }
            let remembered = memoryForHead[index].map { memory[$0] }
            let center = point(remembered?.point ?? mark.point, in: surface)
            let ringRadius = remembered.map { $0.radius * surface.width } ?? radius
            let tint = color(note: remembered?.note ?? mark.note)
            let accent = min(1, max(0, mark.opacity))
            let baseline = min(1, max(0, remembered?.opacity ?? 0)) * 0.34
            // The memory is the base of this very same ring. Release removes
            // only the held accent, never the recall target underneath it.
            disc(in: context, center: center, radius: ringRadius, color: tint,
                 opacity: accent * 0.065)
            circle(in: context, center: center, radius: ringRadius, color: tint,
                   opacity: baseline + (0.82 - baseline) * accent,
                   lineWidth: (0.75 + 0.4 * accent) * scale)
        }
        context.restoreGState()
    }

    static func drawScene(scene: PerformanceScene, chord: HarmonyChord?, marks: [PerformanceMotion.Mark],
                          in context: CGContext, bounds: CGRect) {
        guard !bounds.isEmpty else { return }
        context.saveGState()
        context.clip(to: bounds)
        context.setFillColor(ink)
        context.fill(bounds)

        // Lay out the native instrument in portrait units. The captured
        // playing field retains its aspect even on a different phone.
        let scale = bounds.width / 390
        let sounding = chord ?? scene.accent
        let accent = color(note: sounding.root, minor: sounding.minor)
        let top = bounds.minY + 25 * scale
        let lowerLimit = bounds.maxY - 105 * scale
        let available = CGRect(x: bounds.minX, y: top + 48 * scale, width: bounds.width,
                               height: max(1, lowerLimit - top - 48 * scale))
        let aspect = scene.surfaceAspect.isFinite && scene.surfaceAspect > 0 ? scene.surfaceAspect : 0.6
        let width = min(available.width, available.height * aspect)
        let height = width / aspect
        let surface = CGRect(x: available.midX - width / 2, y: available.midY - height / 2,
                             width: width, height: height)
        if scene.isHarmony {
            drawHarmony(scene: scene, chord: chord, accent: accent, in: context, surface: surface, scale: scale)
            drawHarmonyLoop(scene.harmonyLoop, chord: sounding, accent: accent, in: context,
                            center: CGPoint(x: bounds.midX, y: bounds.maxY - 63 * scale), scale: scale)
        } else {
            context.saveGState()
            context.clip(to: CGRect(x: surface.minX, y: surface.minY, width: surface.width,
                                    height: surface.height * min(1, max(0, scene.visibleHeight))))
            draw(marks: marks, memory: scene.memory, in: context, surface: surface,
                 contactRadius: scene.contactRadius ?? 28.0 / 390)
            context.restoreGState()
            let ringRadius = 30 * scale
            let column = (bounds.width - 36 * scale) / 4
            for (index, loop) in scene.loops.prefix(4).enumerated() {
                let center = CGPoint(x: bounds.minX + 18 * scale + (Double(index) + 0.5) * column,
                                     y: bounds.maxY - (index == 0 || index == 3 ? 53 : 69) * scale)
                drawLoop(loop, accent: accent, in: context, center: center, radius: ringRadius, scale: scale)
            }
        }

        drawRegisters(scene: scene, chord: chord, accent: accent, in: context,
                      center: CGPoint(x: bounds.midX, y: top + 12 * scale), scale: scale)
        context.restoreGState()
    }

    private static func drawRegisters(scene: PerformanceScene, chord: HarmonyChord?, accent: CGColor,
                                      in context: CGContext, center: CGPoint, scale: CGFloat) {
        let row = CGRect(x: center.x - 120 * scale, y: center.y - 24 * scale, width: 240 * scale, height: 48 * scale)
        let outline = CGPath(roundedRect: row, cornerWidth: 15 * scale, cornerHeight: 15 * scale, transform: nil)
        context.addPath(outline)
        context.setFillColor(accent.copy(alpha: 0.025) ?? accent)
        context.setStrokeColor(accent.copy(alpha: 0.18) ?? accent)
        context.setLineWidth(scale)
        context.drawPath(using: .fillStroke)
        let tileWidth = row.width / 4
        for index in 0..<4 {
            let tile = CGRect(x: row.minX + Double(index) * tileWidth, y: row.minY,
                              width: tileWidth, height: row.height)
            let active = index == 3 ? scene.isHarmony : index == scene.selectedRegister && !scene.isHarmony
            if active {
                context.addPath(CGPath(roundedRect: tile.insetBy(dx: scale * 0.5, dy: scale * 0.5),
                                       cornerWidth: 14 * scale, cornerHeight: 14 * scale, transform: nil))
                context.setFillColor(accent.copy(alpha: 0.12) ?? accent)
                context.setStrokeColor(accent.copy(alpha: 0.55) ?? accent)
                context.setLineWidth(scale)
                context.drawPath(using: .fillStroke)
            }
            if index == 3 {
                drawHarmonyTab(scene: scene, chord: chord, accent: accent, in: context, tile: tile, scale: scale)
                continue
            }
            let raised = active && scene.upperOctave
            let wave = CGMutablePath()
            for step in 0...32 {
                let fraction = Double(step) / 32
                let position = CGPoint(x: tile.midX + (fraction - 0.5) * 32 * scale,
                                       y: tile.midY + (raised ? 3 : 0) * scale
                                         - sin(fraction * .pi * 2 * Double(index + 1)) * 5.4 * scale)
                if step == 0 { wave.move(to: position) } else { wave.addLine(to: position) }
            }
            context.addPath(wave)
            context.setStrokeColor(accent.copy(alpha: active ? 1 : 0.48) ?? accent)
            context.setLineWidth(1.9 * scale)
            context.setLineCap(.round)
            context.strokePath()
            if raised {
                let from = CGPoint(x: tile.midX - 4 * scale, y: tile.midY - 11 * scale)
                let to = CGPoint(x: tile.midX + 4 * scale, y: tile.midY - 16 * scale)
                line(in: context, from: from, to: to, color: accent, opacity: 1, width: 1.3 * scale)
                line(in: context, from: CGPoint(x: to.x - 3 * scale, y: to.y), to: to,
                     color: accent, opacity: 1, width: 1.3 * scale)
                line(in: context, from: CGPoint(x: to.x, y: to.y + 3 * scale), to: to,
                     color: accent, opacity: 1, width: 1.3 * scale)
            }
        }
    }

    private static func drawHarmonyTab(scene: PerformanceScene, chord: HarmonyChord?, accent: CGColor,
                                       in context: CGContext, tile: CGRect, scale: CGFloat) {
        let loop = scene.harmonyLoop
        let labels = zip(loop.eventStarts, loop.eventChords)
            .filter { $0.0 >= 0 && $0.0 < 1 }.sorted { $0.0 < $1.0 }
        let currentLabel = chord?.label ?? scene.accent.label
        guard let phase = loop.position, phase.isFinite, labels.count >= 2 else {
            drawLabel(currentLabel, in: context, center: CGPoint(x: tile.midX, y: tile.midY),
                      size: 16 * scale, color: accent, opacity: chord == nil ? 0.7 : 1)
            return
        }

        var position = min(1, max(0, phase))
        var current = labels.lastIndex { $0.0 <= position } ?? labels.count - 1
        let scheduledNext = (current + 1) % labels.count
        // The chord event can precede the next sampled UI playhead.
        if let chord, chord != labels[current].1, chord == labels[scheduledNext].1 {
            current = scheduledNext
            position = labels[current].0
        }
        let next = (current + 1) % labels.count
        let span = (labels[next].0 - labels[current].0 + 1).truncatingRemainder(dividingBy: 1)
        let elapsed = (position - labels[current].0 + 1).truncatingRemainder(dividingBy: 1)
        let progress = span > 0 ? min(1, elapsed / span) : 0
        let y = tile.midY - 3 * scale
        drawLabel(chord?.label ?? labels[current].1.label, in: context,
                  center: CGPoint(x: tile.midX - 13 * scale, y: y),
                  size: 13 * scale, color: accent, opacity: chord == nil ? 0.62 : 1)
        drawLabel(labels[next].1.label, in: context, center: CGPoint(x: tile.midX + 13 * scale, y: y),
                  size: 13 * scale, color: accent, opacity: 0.38)
        let start = CGPoint(x: tile.midX - 17 * scale, y: tile.midY + 9 * scale)
        line(in: context, from: start, to: CGPoint(x: start.x + 34 * scale, y: start.y),
             color: accent, opacity: 0.18, width: 1.5 * scale)
        if progress > 0 {
            line(in: context, from: start, to: CGPoint(x: start.x + 34 * progress * scale, y: start.y),
                 color: accent, opacity: loop.muted ? 0.4 : 0.9, width: 1.5 * scale)
        }
    }

    private static func drawHarmony(scene: PerformanceScene, chord: HarmonyChord?, accent: CGColor,
                                    in context: CGContext, surface: CGRect, scale: CGFloat) {
        let diameter = min(surface.width - 12 * scale, surface.height, 340 * scale)
        guard diameter > 0 else { return }
        let center = CGPoint(x: surface.midX, y: surface.midY)
        for radius in [0.19, 0.39] {
            circle(in: context, center: center, radius: diameter * radius, color: accent,
                   opacity: 0.13, lineWidth: 0.8 * scale)
        }
        for (index, choice) in scene.choices.enumerated() {
            let angle = [-210.0, -90, 30][index % 3] * .pi / 180
            let radius = diameter * (index < 3 ? 0.39 : 0.19)
            let size = scale * (index < 3 ? 54 : 44)
            let position = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            let selected = chord?.rootPitchClass == choice.rootPitchClass && chord?.minor == choice.minor
            let tint = color(note: choice.root, minor: choice.minor)
            disc(in: context, center: position, radius: size / 2, color: ink, opacity: 1)
            disc(in: context, center: position, radius: size / 2, color: tint, opacity: selected ? 0.23 : 0.06)
            circle(in: context, center: position, radius: size / 2, color: tint,
                   opacity: selected ? 0.95 : 0.56, lineWidth: (selected ? 1.7 : 1) * scale)
            drawLabel(choice.label, in: context, center: position, size: (index < 3 ? 18 : 15) * scale,
                      color: tint, opacity: selected ? 1 : 0.8)
        }
    }

    private static func drawLoop(_ loop: PerformanceScene.Loop, accent: CGColor, in context: CGContext,
                                 center: CGPoint, radius: CGFloat, scale: CGFloat) {
        let tint = loop.recording ? record : accent
        let opacity = loop.muted ? 0.28 : 0.9
        disc(in: context, center: center, radius: radius, color: tint, opacity: 0.025)
        circle(in: context, center: center, radius: radius, color: tint, opacity: 0.24, lineWidth: 0.7 * scale)
        if loop.peaks.isEmpty {
            disc(in: context, center: center, radius: 2 * scale, color: tint, opacity: 0.35)
        } else {
            for (index, peak) in loop.peaks.enumerated() where peak > 0.001 {
                let extent = (1 + min(1, Double(peak) * 1.6) * 8) * scale
                let phase = (Double(index) + 0.5) / Double(loop.peaks.count)
                line(in: context, from: orbitPoint(phase, center: center, radius: radius - extent),
                     to: orbitPoint(phase, center: center, radius: radius + extent),
                     color: tint, opacity: opacity, width: 1.5 * scale)
            }
        }
        if let phase = loop.position {
            disc(in: context, center: orbitPoint(phase, center: center, radius: radius),
                 radius: 2.5 * scale, color: tint, opacity: opacity)
        }
    }

    private static func drawHarmonyLoop(_ loop: PerformanceScene.Loop, chord: HarmonyChord, accent: CGColor,
                                        in context: CGContext, center: CGPoint, scale: CGFloat) {
        let outer = 48 * scale
        let inner = 29 * scale
        let tint = loop.recording ? record : accent
        let opacity = loop.muted ? 0.4 : 1
        circle(in: context, center: center, radius: inner, color: accent, opacity: 0.3, lineWidth: 0.8 * scale)
        circle(in: context, center: center, radius: outer, color: tint, opacity: 0.15, lineWidth: 1.8 * scale)
        let events = loop.eventStarts.enumerated().map { index, phase in
            HarmonyEvent(time: phase, chord: loop.eventChords.indices.contains(index) ? loop.eventChords[index] : chord)
        }
        let markers = HarmonyEventLayout.markers(events: events, duration: 1)
        let badgeRadius = min(8 * scale, inner * sin(.pi / Double(max(3, markers.count))) * 0.82)
        for marker in markers {
            let event = events[marker.eventIndex]
            let eventColor = color(note: event.chord.root, minor: event.chord.minor)
            let tickStart = orbitPoint(marker.anchorPhase, center: center, radius: outer - 5 * scale)
            let badge = orbitPoint(marker.badgePhase, center: center, radius: inner)
            line(in: context, from: badge, to: tickStart, color: eventColor,
                 opacity: opacity * 0.28, width: 0.7 * scale)
            line(in: context, from: tickStart,
                 to: orbitPoint(marker.anchorPhase, center: center, radius: outer + 2 * scale),
                 color: eventColor, opacity: opacity * 0.72, width: 1.1 * scale)
            disc(in: context, center: badge, radius: badgeRadius, color: ink, opacity: 1)
            disc(in: context, center: badge, radius: badgeRadius, color: eventColor, opacity: opacity * 0.12)
            circle(in: context, center: badge, radius: badgeRadius, color: eventColor,
                   opacity: opacity * 0.82, lineWidth: 1.2 * scale)
        }
        if let phase = loop.position {
            let path = CGMutablePath()
            path.addArc(center: center, radius: outer, startAngle: -.pi / 2,
                        endAngle: min(1, max(0, phase)) * 2 * .pi - .pi / 2, clockwise: false)
            context.setStrokeColor(tint.copy(alpha: opacity) ?? tint)
            context.setLineWidth(2.2 * scale)
            context.addPath(path)
            context.strokePath()
            disc(in: context, center: orbitPoint(phase, center: center, radius: outer),
                 radius: 2.5 * scale, color: tint, opacity: opacity)
        }
        drawLabel(chord.label, in: context, center: center, size: 16 * scale, color: accent, opacity: opacity * 0.85)
    }

    private static func point(_ point: SurfacePoint, in bounds: CGRect) -> CGPoint {
        CGPoint(x: bounds.minX + point.x * bounds.width, y: bounds.minY + point.y * bounds.height)
    }

    private static func orbitPoint(_ phase: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        let angle = phase * 2 * .pi - .pi / 2
        return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
    }

    private static func color(note: Int, minor: Bool = false) -> CGColor {
        let pitchClass = (note % 12 + 12) % 12
        let hue = Double((pitchClass * 7) % 12) / 2
        let brightness = minor ? 0.79 : 0.97
        let chroma = brightness * (minor ? 0.42 : 0.64)
        let middle = chroma * (1 - abs(hue.truncatingRemainder(dividingBy: 2) - 1))
        let rgb: (Double, Double, Double)
        switch Int(hue) {
        case 0: rgb = (chroma, middle, 0)
        case 1: rgb = (middle, chroma, 0)
        case 2: rgb = (0, chroma, middle)
        case 3: rgb = (0, middle, chroma)
        case 4: rgb = (middle, 0, chroma)
        default: rgb = (chroma, 0, middle)
        }
        let floor = brightness - chroma
        return CGColor(red: rgb.0 + floor, green: rgb.1 + floor, blue: rgb.2 + floor, alpha: 1)
    }

    private static func disc(in context: CGContext, center: CGPoint, radius: CGFloat, color: CGColor, opacity: Double) {
        context.setFillColor(color.copy(alpha: opacity) ?? color)
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private static func circle(in context: CGContext, center: CGPoint, radius: CGFloat, color: CGColor,
                               opacity: Double, lineWidth: CGFloat) {
        guard radius > 0 else { return }
        context.setStrokeColor(color.copy(alpha: opacity) ?? color)
        context.setLineWidth(lineWidth)
        context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private static func line(in context: CGContext, from start: CGPoint, to end: CGPoint,
                             color: CGColor, opacity: Double, width: CGFloat) {
        context.setStrokeColor(color.copy(alpha: opacity) ?? color)
        context.setLineWidth(width)
        context.setLineCap(.round)
        context.move(to: start)
        context.addLine(to: end)
        context.strokePath()
    }

    private static func drawLabel(_ text: String, in context: CGContext, center: CGPoint, size: CGFloat,
                                  color: CGColor, opacity: Double) {
        let font = CTFontCreateWithName("TimesNewRomanPS-ItalicMT" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): color.copy(alpha: opacity) ?? color
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        context.saveGState()
        context.translateBy(x: center.x - width / 2, y: center.y + (ascent - descent) / 2)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

}
