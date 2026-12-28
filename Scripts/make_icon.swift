import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Run: swift Scripts/make_icon.swift /absolute/project/path
// Draw directly into a supported 32-bit RGB Core Graphics bitmap. The previous
// 24-bit NSBitmapImageRep/AppKit graphics context silently produced a black PNG.
// Assets remain opaque, square and unmasked; iOS applies its own icon silhouette.
let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? FileManager.default.currentDirectoryPath)
let iconDirectory = root.appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset")
let previewURL = root.appendingPathComponent("Artifacts/icon-preview.png")
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [red, green, blue, alpha])!
}
func bitmap(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
              bytesPerRow: width * 4, space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}
func writePNG(_ image: CGImage, to url: URL) throws {
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "SomeStrangeMusic.Icon", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "Could not encode opaque icon PNG"])
    }
}

let canvas = bitmap(1024, 1024)
canvas.setFillColor(color(0.035, 0.047, 0.063))
canvas.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
let background = CGGradient(colorsSpace: colorSpace,
    colors: [color(0.12, 0.135, 0.145), color(0.035, 0.047, 0.063)] as CFArray,
    locations: [0, 1])!
canvas.drawRadialGradient(background, startCenter: CGPoint(x: 300, y: 770), startRadius: 0,
                          endCenter: CGPoint(x: 380, y: 600), endRadius: 840, options: [.drawsAfterEndLocation])

struct Ring {
    let x: CGFloat
    let y: CGFloat
    let radius: CGFloat
    let hue: CGColor
    let phase: CGFloat
    let energy: CGFloat
}
let rings = [
    Ring(x: 330, y: 690, radius: 157, hue: color(1.0, 0.70, 0.40), phase: 0.3, energy: 15),
    Ring(x: 694, y: 690, radius: 145, hue: color(0.63, 0.83, 0.78), phase: 1.7, energy: 8),
    Ring(x: 330, y: 330, radius: 145, hue: color(0.79, 0.62, 0.88), phase: 3.0, energy: 10),
    Ring(x: 694, y: 330, radius: 157, hue: color(0.98, 0.84, 0.63), phase: 4.5, energy: 13)
]

// Four performed loops: substantial luminous contours remain clear at icon
// size, while their gently irregular oscillation carries the instrument's feel.
// Decorative icon geometry is deterministic and never claims to be audio data.
for ring in rings {
    let path = CGMutablePath()
    for sample in 0...360 {
        let angle = CGFloat(sample) / 360 * .pi * 2
        let envelope = pow(max(0, cos(angle - ring.phase)), 4)
        let ripple = ring.energy * envelope * sin(angle * 11 + ring.phase)
        let radius = ring.radius + ripple
        let point = CGPoint(x: ring.x + radius * cos(angle), y: ring.y + radius * sin(angle))
        if sample == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    canvas.saveGState()
    canvas.setLineJoin(.round)
    canvas.setLineCap(.round)
    for (width, opacity): (CGFloat, CGFloat) in [(72, 0.025), (50, 0.045), (34, 0.10)] {
        canvas.setStrokeColor(ring.hue.copy(alpha: opacity)!)
        canvas.setLineWidth(width)
        canvas.addPath(path)
        canvas.strokePath()
    }
    canvas.setShadow(offset: .zero, blur: 28, color: ring.hue.copy(alpha: 0.5))
    canvas.setStrokeColor(ring.hue)
    canvas.setLineWidth(19)
    canvas.addPath(path)
    canvas.strokePath()
    canvas.setShadow(offset: .zero, blur: 0, color: nil)
    canvas.setStrokeColor(color(1, 0.96, 0.87, 0.32))
    canvas.setLineWidth(3)
    canvas.addPath(path)
    canvas.strokePath()
    canvas.restoreGState()
}

// A single warm playhead makes the mark feel alive without relying on a glyph.
let playhead = CGPoint(x: rings[0].x + 157 * cos(.pi * 0.23), y: rings[0].y + 157 * sin(.pi * 0.23))
canvas.setFillColor(color(1, 0.94, 0.77))
canvas.setShadow(offset: .zero, blur: 18, color: color(1, 0.74, 0.4, 0.9))
canvas.fillEllipse(in: CGRect(x: playhead.x - 15, y: playhead.y - 15, width: 30, height: 30))
canvas.setShadow(offset: .zero, blur: 0, color: nil)
let iconImage = canvas.makeImage()!
try FileManager.default.createDirectory(at: iconDirectory, withIntermediateDirectories: true)
try writePNG(iconImage, to: iconDirectory.appendingPathComponent("AppIcon.png"))
try """
{
  "images": [{"filename": "AppIcon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
  "info": {"author": "xcode", "version": 1}
}
""".write(to: iconDirectory.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)

// Review sheet: large icon plus actual 128- and 64-pixel home-screen examples.
let preview = bitmap(1040, 680)
preview.setFillColor(color(0.16, 0.18, 0.21))
preview.fill(CGRect(x: 0, y: 0, width: 1040, height: 680))
for frame in [CGRect(x: 60, y: 60, width: 560, height: 560),
              CGRect(x: 730, y: 370, width: 128, height: 128),
              CGRect(x: 762, y: 210, width: 64, height: 64)] {
    preview.saveGState()
    preview.addPath(CGPath(roundedRect: frame, cornerWidth: frame.width * 0.225,
                           cornerHeight: frame.height * 0.225, transform: nil))
    preview.clip()
    preview.interpolationQuality = .high
    preview.draw(iconImage, in: frame)
    preview.restoreGState()
}
try FileManager.default.createDirectory(at: previewURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try writePNG(preview.makeImage()!, to: previewURL)
print(iconDirectory.appendingPathComponent("AppIcon.png").path)
print(previewURL.path)
