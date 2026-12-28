import SwiftUI

/// A demonstration of the ready instrument, never a request for training data.
/// Five pages: note memory, registers, several fingers, loops, harmony. Each
/// page loops on `beat`; the model plays the matching sound on the same beat.
struct InstrumentTutorial: View {
    static let cycles = [10,6,4,7,8]
    let topic: Int
    let beat: Int
    let active: Bool
    let accent: Color
    /// Notes of the remembered phrase on page 0, one per ring.
    var memoryNotes: [Int] = []
    var ringDiameter: Double = 56
    var keyLabel: String = ""
    var chords: [HarmonyChord] = []
    var noteColour: (Int) -> Color = { _ in .white }
    var chordColour: (HarmonyChord) -> Color = { _ in .white }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var step: Int { beat % Self.cycles[min(max(0,topic),Self.cycles.count-1)] }
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                switch topic {
                case 0: NoteMemoryDemonstration(step:active ? step : 7,notes:memoryNotes,diameter:ringDiameter,
                                                accent:accent,colour:noteColour,size:size)
                case 1:
                    RegisterDemonstration(step:active ? step : 0,keyLabel:keyLabel,accent:accent)
                        .frame(width:min(320,size.width*0.9),height:140)
                        .position(x:size.width/2,y:size.height*0.36)
                case 2: chordsPage(size)
                case 3: LoopDemonstration(step:active ? step : 2,accent:accent,size:size)
                default: HarmonyDemonstration(step:active ? step : 6,chords:chords,keyLabel:keyLabel,
                                              accent:accent,colour:chordColour,size:size)
                }
            }.animation(reduceMotion ? nil : .easeInOut(duration:0.25),value:beat)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    /// Three scattered contacts sound together on the open field.
    private func chordsPage(_ size: CGSize) -> some View {
        let points = [CGPoint(x:0.3,y:0.43),CGPoint(x:0.53,y:0.66),CGPoint(x:0.72,y:0.36)]
        return ZStack {
            ForEach(points.indices,id:\.self) { i in
                Circle().stroke(accent.opacity(active ? (i == 0 ? 0.9 : 0.6) : 0.25),lineWidth:i == 0 ? 2 : 1)
                    .background(Circle().fill(accent.opacity(active ? 0.08 : 0))).frame(width:42,height:42)
                    .position(x:size.width*points[i].x,y:size.height*points[i].y)
            }
            Image(systemName:"hand.tap").font(.system(size:25,weight:.ultraLight))
                .foregroundStyle(accent.opacity(0.4)).position(x:size.width*0.5,y:size.height*0.84)
        }
    }
}

/// Page 0. Each touch leaves a thin ring at its note, in the note's colour.
/// The rings stay while the phrase goes on, a touch on one repeats its note,
/// and after the hand rests they all fade out together.
private struct NoteMemoryDemonstration: View {
    static let phrase = [CGPoint(x:0.2,y:0.66),CGPoint(x:0.33,y:0.47),CGPoint(x:0.47,y:0.6),
                         CGPoint(x:0.6,y:0.36),CGPoint(x:0.72,y:0.5),CGPoint(x:0.83,y:0.28)]
    /// The ring touched again on the repeat beat.
    static let repeated = 2
    let step: Int
    let notes: [Int]
    let diameter: Double
    let accent: Color
    let colour: (Int) -> Color
    let size: CGSize
    private var touched: Int? { step <= 5 ? step : step == 7 ? Self.repeated : nil }
    private var fade: Double { step == 8 ? 0.45 : step == 9 ? 0.1 : 1 }
    var body: some View {
        ZStack {
            ForEach(Self.phrase.indices,id:\.self) { i in
                let tint = notes.indices.contains(i) ? colour(notes[i]) : accent
                let at = CGPoint(x:size.width*Self.phrase[i].x,y:size.height*Self.phrase[i].y)
                let shown = i <= step || step > 5
                let held = touched == i
                Circle().stroke(tint.opacity(held ? 0.8 : 0.5),lineWidth:held ? 1.2 : 0.9)
                    .background(Circle().fill(tint.opacity(held ? 0.12 : 0)))
                    .frame(width:diameter,height:diameter)
                    .opacity(shown ? fade : 0)
                    .position(at)
            }
            if let touched {
                Image(systemName:"hand.tap").font(.system(size:24,weight:.ultraLight))
                    .foregroundStyle(accent.opacity(0.7))
                    .position(x:size.width*Self.phrase[touched].x+6,y:size.height*Self.phrase[touched].y+diameter*0.75)
            }
            Image(systemName:"hourglass").font(.system(size:22,weight:.ultraLight))
                .foregroundStyle(accent.opacity(step >= 8 ? 0.75 : 0.18))
                .position(x:size.width*0.8,y:size.height*0.84)
            HStack(spacing:24) {
                Image(systemName:"arrow.up.and.down")
                Image(systemName:"arrow.left.and.right")
            }.font(.system(size:19,weight:.ultraLight)).foregroundStyle(accent.opacity(0.35))
                .position(x:size.width*0.27,y:size.height*0.84)
        }
    }
}

/// Page 1. The top row as it is: the sound button, three registers and the
/// harmony tab. Tapping the selected register again raises it by an octave.
private struct RegisterDemonstration: View {
    let step: Int
    let keyLabel: String
    let accent: Color
    private var raised: Bool { step == 1 || step == 3 }
    private var sound: Bool { step >= 4 }
    var body: some View {
        VStack(spacing:18) {
            HStack(spacing:8) {
                Image(systemName:"waveform.path").font(.system(size:19,weight:.light))
                    .foregroundStyle(accent.opacity(sound ? 1 : 0.4)).frame(width:40,height:44)
                    .background(Circle().fill(accent.opacity(sound ? 0.12 : 0)))
                HStack(spacing:0) {
                    ForEach(0..<3,id:\.self) { register in tile(register) }
                    ChordName(text:keyLabel,size:14,colour:accent.opacity(0.4)).frame(maxWidth:.infinity,minHeight:48)
                }.frame(height:56)
                    .background(accent.opacity(0.025),in:RoundedRectangle(cornerRadius:15))
                    .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(accent.opacity(0.18),lineWidth:1))
            }
            GeometryReader { g in
                // The hand sits under the gesture of this beat.
                Image(systemName:"hand.tap").font(.system(size:29,weight:.ultraLight))
                    .foregroundStyle(accent.opacity(0.65))
                    .position(x:sound ? 20 : 48+(g.size.width-48)*3/8,y:22)
            }.frame(height:44)
        }
    }
    private func tile(_ index: Int) -> some View {
        let selected = index == 1
        let lifted = selected && raised
        return ZStack {
            RoundedRectangle(cornerRadius:14).fill(accent.opacity(selected ? 0.12 : 0))
            RoundedRectangle(cornerRadius:14).strokeBorder(accent.opacity(selected ? 0.55 : 0),lineWidth:1)
            wave(cycles:index+1)
                .stroke(accent.opacity(selected ? 1 : 0.48),style:StrokeStyle(lineWidth:1.9,lineCap:.round))
                .frame(width:32,height:12).offset(y:lifted ? 3 : 0)
            if lifted {
                lift.stroke(accent,style:StrokeStyle(lineWidth:1.3,lineCap:.round,lineJoin:.round))
                    .frame(width:13,height:8).offset(y:-14)
                VStack {
                    Spacer()
                    ZStack(alignment:.bottom) {
                        Ellipse().fill(accent.opacity(0.12)).frame(width:36,height:16).blur(radius:6)
                        Capsule().fill(accent.opacity(0.82)).frame(width:28,height:1.5)
                    }
                }.padding(.bottom,4)
            }
        }.frame(maxWidth:.infinity,minHeight:48)
    }
    private func wave(cycles: Int) -> Path {
        Path { path in
            for step in 0...48 {
                let x = Double(step)/48
                let point = CGPoint(x:x*32,y:6-sin(x * Double.pi*2*Double(cycles))*5.4)
                if step == 0 { path.move(to:point) } else { path.addLine(to:point) }
            }
        }
    }
    private var lift: Path {
        Path { path in
            path.move(to:CGPoint(x:0,y:4))
            path.addQuadCurve(to:CGPoint(x:13,y:0),control:CGPoint(x:6.5,y:8))
            path.move(to:CGPoint(x:9,y:0)); path.addLine(to:CGPoint(x:13,y:0))
            path.addLine(to:CGPoint(x:13,y:4))
        }
    }
}

/// A loop ring drawn like the real one: rim, recorded peaks on the rim,
/// a playhead, the inner volume arc, and a dashed rim while armed.
private struct TutorialRing: View {
    var armed = false
    var recording = false
    var recorded = 0.0
    var playhead: Double?
    var muted = false
    var gain: Double?
    var selected = false
    var segments: [Color] = []
    let accent: Color
    private static let record = Color(red:1,green:0.36,blue:0.27)
    var body: some View {
        Canvas { context,size in
            let centre = CGPoint(x:size.width/2,y:size.height/2)
            let radius = max(1,min(size.width,size.height)/2-11)
            let ink = recording ? Self.record : accent
            let rim = Path(ellipseIn:CGRect(x:centre.x-radius,y:centre.y-radius,width:radius*2,height:radius*2))
            context.fill(rim,with:.color(ink.opacity(selected ? 0.065 : 0.025)))
            context.stroke(rim,with:.color(ink.opacity(selected || armed ? 0.7 : 0.24)),
                           style:StrokeStyle(lineWidth:selected ? 1.4 : 0.7,dash:armed ? [3,4] : []))
            let bins = 40, filled = Int(Double(bins)*min(1,max(0,recorded)))
            for i in 0..<filled {
                let angle = (Double(i)+0.5)/Double(bins)*2*Double.pi-Double.pi/2
                let extent = 1+abs(sin(Double(i)*1.7))*6
                var bar = Path()
                bar.move(to:CGPoint(x:centre.x+cos(angle)*(radius-extent),y:centre.y+sin(angle)*(radius-extent)))
                bar.addLine(to:CGPoint(x:centre.x+cos(angle)*(radius+extent),y:centre.y+sin(angle)*(radius+extent)))
                let tint = segments.isEmpty ? ink : segments[min(segments.count-1,i*segments.count/max(1,filled))]
                context.stroke(bar,with:.color(tint.opacity(muted ? 0.28 : 0.9)),style:StrokeStyle(lineWidth:1.5,lineCap:.round))
            }
            if filled == 0 {
                context.fill(Path(ellipseIn:CGRect(x:centre.x-2,y:centre.y-2,width:4,height:4)),with:.color(ink.opacity(0.35)))
            }
            if let gain {
                var level = Path()
                level.addArc(center:centre,radius:max(1,radius-14),startAngle:.degrees(-90),
                             endAngle:.degrees(-90+360*gain),clockwise:false)
                context.stroke(level,with:.color(ink.opacity(0.9)),style:StrokeStyle(lineWidth:2,lineCap:.round))
            }
            if let playhead {
                let angle = playhead*2*Double.pi-Double.pi/2
                let x = centre.x+cos(angle)*radius, y = centre.y+sin(angle)*radius
                context.fill(Path(ellipseIn:CGRect(x:x-2.5,y:y-2.5,width:5,height:5)),with:.color(ink.opacity(muted ? 0.28 : 0.9)))
            }
        }
    }
}

/// Page 3. The four bottom rings with the play button between them. One ring
/// walks through every gesture it has: tap to arm, play to record, tap to
/// close, swipe sideways to mute and unmute, drag vertically for volume,
/// double-tap to delete.
private struct LoopDemonstration: View {
    let step: Int
    let accent: Color
    let size: CGSize
    private static let record = Color(red:1,green:0.36,blue:0.27)
    private var gesture: (symbol: String, effect: String) {
        switch step {
        case 0: ("hand.tap","circle.dotted")
        case 1: ("music.note","record.circle")
        case 2: ("hand.tap","repeat")
        case 3: ("arrow.left.and.right","speaker.slash")
        case 4: ("arrow.left.and.right","speaker.wave.2")
        case 5: ("arrow.up.and.down","speaker.wave.1")
        default: ("hand.tap","xmark")
        }
    }
    var body: some View {
        let side = min(84,(size.width-54)/4)
        let rowY = size.height*0.8
        ZStack {
            HStack(spacing:18) {
                Image(systemName:gesture.symbol)
                if step == 6 { Image(systemName:"hand.tap") }
                Image(systemName:"arrow.right").font(.system(size:16,weight:.ultraLight)).opacity(0.5)
                Image(systemName:gesture.effect).foregroundStyle(step == 1 ? Self.record : accent)
            }.font(.system(size:28,weight:.ultraLight)).foregroundStyle(accent)
                .position(x:size.width/2,y:size.height*0.42)
            HStack(alignment:.center,spacing:6) {
                ForEach(0..<4,id:\.self) { track in
                    ring(track).frame(width:side,height:side).offset(y:track == 0 || track == 3 ? 0 : -16)
                }
            }.position(x:size.width/2,y:rowY)
            Image(systemName:step >= 2 && step < 6 ? "pause.fill" : "play.fill").font(.system(size:13,weight:.light))
                .foregroundStyle(accent.opacity(0.85)).frame(width:34,height:34)
                .background(Circle().strokeBorder(accent.opacity(0.35),lineWidth:1))
                .position(x:size.width/2,y:rowY+side/2-8)
        }
    }
    @ViewBuilder private func ring(_ track: Int) -> some View {
        if track == 1 {
            let recorded = step == 1 ? 0.55 : (2...5).contains(step) ? 1.0 : 0
            TutorialRing(armed:step == 0,recording:step == 1,recorded:recorded,
                         playhead:(2...5).contains(step) ? 0.3+Double(step)*0.17 : nil,
                         muted:step == 3,gain:step == 5 ? 0.45 : nil,selected:true,accent:accent)
                .offset(x:step == 3 || step == 4 ? 18 : 0)
                .rotationEffect(.degrees(step == 3 || step == 4 ? 5 : 0))
        } else {
            TutorialRing(recorded:track == 0 ? 1 : 0,playhead:track == 0 && (2...5).contains(step) ? Double(step)*0.21 : nil,
                         accent:accent).opacity(0.7)
        }
    }
}

/// Page 4. The harmony tab opens the chord circle; the harmony ring records
/// chord changes; the chain in settings lets new melody notes follow them.
private struct HarmonyDemonstration: View {
    /// Chosen chord on each beat, as an index into `chords`.
    static let choices: [Int?] = [nil,3,nil,0,1,2,nil,nil]
    let step: Int
    let chords: [HarmonyChord]
    let keyLabel: String
    let accent: Color
    let colour: (HarmonyChord) -> Color
    let size: CGSize
    private static let record = Color(red:1,green:0.36,blue:0.27)
    private var chosen: Int? {
        (0...step).reversed().lazy.compactMap { Self.choices[$0] }.first.flatMap { chords.indices.contains($0) ? $0 : nil }
    }
    private var recordedChords: [Color] {
        [0,1,2].filter { chords.indices.contains($0) }.prefix(step >= 6 ? 3 : max(0,step-2)).map { colour(chords[$0]) }
    }
    var body: some View {
        let diameter = min(size.width*0.62,size.height*0.42,230)
        let centre = CGPoint(x:size.width/2,y:size.height*0.4)
        ZStack {
            tab.position(x:size.width/2+90,y:52)
            ForEach([0.19,0.39],id:\.self) { radius in
                Circle().stroke(accent.opacity(0.13),lineWidth:0.8)
                    .frame(width:diameter*radius*2,height:diameter*radius*2).position(centre)
            }
            ForEach(Array(chords.prefix(6).enumerated()),id:\.offset) { index,chord in
                let angle = [-210.0,-90,30][index%3] * .pi/180
                let radius = diameter*(index < 3 ? 0.39 : 0.19)
                let selected = chosen == index
                ZStack {
                    Circle().fill(colour(chord).opacity(selected ? 0.23 : 0.06))
                    Circle().strokeBorder(colour(chord).opacity(selected ? 0.95 : 0.5),lineWidth:selected ? 1.7 : 1)
                    ChordName(text:chord.label,size:index < 3 ? 16 : 13,colour:colour(chord).opacity(selected ? 1 : 0.7))
                }.frame(width:index < 3 ? 46 : 38,height:index < 3 ? 46 : 38)
                    .shadow(color:colour(chord).opacity(selected ? 0.25 : 0),radius:10)
                    .position(x:centre.x+cos(angle)*radius,y:centre.y+sin(angle)*radius)
            }
            if let chosen, Self.choices[step] != nil {
                let angle = [-210.0,-90,30][chosen%3] * .pi/180
                let radius = diameter*(chosen < 3 ? 0.39 : 0.19)
                Image(systemName:"hand.tap").font(.system(size:22,weight:.ultraLight)).foregroundStyle(accent.opacity(0.7))
                    .position(x:centre.x+cos(angle)*radius+8,y:centre.y+sin(angle)*radius+34)
            }
            loopRing.frame(width:76,height:76).position(x:size.width*0.5,y:size.height*0.82)
            if step == 2 || step == 6 {
                Image(systemName:"hand.tap").font(.system(size:22,weight:.ultraLight)).foregroundStyle(accent.opacity(0.7))
                    .position(x:size.width*0.5+8,y:size.height*0.82+46)
            }
            HStack(spacing:6) {
                Image(systemName:"link")
                Image(systemName:"music.note")
            }.font(.system(size:20,weight:.ultraLight)).foregroundStyle(accent.opacity(step == 7 ? 1 : 0.22))
                .position(x:size.width*0.84,y:size.height*0.82)
        }
    }
    private var tab: some View {
        VStack(spacing:4) {
            ChordName(text:chosen.map { chords[$0].label } ?? keyLabel,size:14,colour:accent).frame(width:52,height:40)
                .background(RoundedRectangle(cornerRadius:12).fill(accent.opacity(step == 0 ? 0.14 : 0.05)))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(accent.opacity(step == 0 ? 0.6 : 0.2),lineWidth:1))
            Image(systemName:"hand.tap").font(.system(size:20,weight:.ultraLight))
                .foregroundStyle(accent.opacity(step == 0 ? 0.7 : 0))
        }
    }
    private var loopRing: some View {
        let recording = (3...5).contains(step)
        return TutorialRing(armed:step == 2,recording:recording,
                            recorded:recording ? Double(step-2)/3 : step >= 6 ? 1 : 0,
                            playhead:step >= 6 ? (step == 6 ? 0.1 : 0.45) : nil,
                            selected:true,segments:recordedChords,accent:accent)
    }
}

/// A chord name drawn into a canvas, so the picture stays out of the
/// accessibility tree; the page's spoken description lives on the surface.
private struct ChordName: View {
    let text: String
    let size: Double
    let colour: Color
    var body: some View {
        Canvas { context,bounds in
            context.draw(Text(text).font(.system(size:size,weight:.light,design:.serif)).italic().foregroundColor(colour),
                         at:CGPoint(x:bounds.width/2,y:bounds.height/2))
        }
    }
}
