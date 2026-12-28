import SwiftUI

/// Audio on the circumference; the circle never implies a predetermined tempo
/// or duration. During capture its full rim represents elapsed audio so far.
struct LoopSlotRing: View {
    let waveform: AudioWaveformSnapshot?
    let selected: Bool
    let recording: Bool
    let muted: Bool
    let playbackPosition: Double?
    let accent: Color
    var gain: Double = 1
    var manipulation: LoopSlotGesture.Feedback? = nil

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width/2, y: size.height/2)
            let radius = max(1, min(size.width,size.height)/2-11)
            let ink: Color = recording ? .init(red: 1, green: 0.36, blue: 0.27) : accent
            let opacity = muted ? 0.28 : 0.9
            let bounds = CGRect(x: center.x-radius, y: center.y-radius, width: radius*2, height: radius*2)
            context.fill(Path(ellipseIn: bounds), with: .color(ink.opacity(selected ? 0.065 : 0.025)))
            context.stroke(Path(ellipseIn: bounds), with: .color(ink.opacity(selected ? 0.7 : 0.24)), lineWidth: selected ? 1.4 : 0.7)
            if let waveform, waveform.recordedFrames > 0 {
                for index in waveform.peaks.indices {
                    guard let range = waveform.normalizedRange(forBin: index) else { continue }
                    let fraction = (range.lowerBound+range.upperBound)/2
                    let angle = fraction*2*Double.pi-Double.pi/2
                    let amplitude = min(1, Double(waveform.peaks[index])*1.6)
                    guard amplitude > 0.002 else { continue }
                    // Stereo peak envelope is symmetric about the rim. Quiet
                    // intervals remain blank at their real temporal positions.
                    let extent = 1 + amplitude*8
                    var bar = Path()
                    bar.move(to: CGPoint(x: center.x+cos(angle)*(radius-extent), y: center.y+sin(angle)*(radius-extent)))
                    bar.addLine(to: CGPoint(x: center.x+cos(angle)*(radius+extent), y: center.y+sin(angle)*(radius+extent)))
                    context.stroke(bar, with: .color(ink.opacity(opacity)), style: StrokeStyle(lineWidth:1.5, lineCap:.round))
                }
            } else {
                context.fill(Path(ellipseIn:CGRect(x:center.x-2,y:center.y-2,width:4,height:4)),with:.color(ink.opacity(0.35)))
            }
            // Volume has its own inner arc, leaving recorded PCM peaks intact.
            if selected || manipulation?.gain != nil {
                var level = Path()
                level.addArc(center:center,radius:max(1,radius-14),startAngle:.degrees(-90),
                             endAngle:.degrees(-90+360*min(1,max(0,gain))),clockwise:false)
                context.stroke(level,with:.color(ink.opacity(manipulation?.gain != nil ? 0.9 : 0.3)),
                               style:StrokeStyle(lineWidth:2,lineCap:.round))
            }
            if let playbackPosition {
                let angle = min(1,max(0,playbackPosition))*2*Double.pi-Double.pi/2
                let x = center.x+cos(angle)*radius, y = center.y+sin(angle)*radius
                context.fill(Path(ellipseIn:CGRect(x:x-2.5,y:y-2.5,width:5,height:5)),with:.color(ink.opacity(opacity)))
            }
        }
        .overlay {
            if let manipulation {
                Image(systemName:manipulation.gain != nil ? (gain < 0.01 ? "speaker.slash" : "speaker.wave.2") : (muted ? "speaker.wave.2.fill" : "speaker.slash.fill"))
                    .font(.system(size:17,weight:.light))
                    .foregroundStyle(accent.opacity(manipulation.recognized || manipulation.gain != nil ? 1 : 0.4))
                    .scaleEffect(manipulation.recognized ? 1.15 : 1)
            }
        }
        .offset(x:CGFloat((manipulation?.offset ?? 0)*0.75))
        .rotationEffect(.degrees((manipulation?.offset ?? 0)*0.12))
        .animation(manipulation == nil ? .spring(response:0.32,dampingFraction:0.66) : nil,value:manipulation)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
