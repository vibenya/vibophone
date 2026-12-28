import SwiftUI

/// A reusable instrument surface: the three outer harmonic functions and their
/// related inner triads share the same upright triangle, with tonic at the top.
struct HarmonySurface: View {
    @ObservedObject var model: InstrumentModel
    let enabled: Bool
    var body: some View {
        GeometryReader { geometry in
            let diameter = max(1,min(geometry.size.width-12,geometry.size.height,340))
            HarmonyCircleControl(chords:model.harmonyChoices,active:model.activeHarmony,
                                 accent:model.accent,color:model.harmonyColor,
                                 onChoose:model.chooseHarmony,onRelease:model.disableHarmony,
                                 harmonyEnabled:model.harmonyIsEnabled)
                .frame(width:diameter,height:diameter)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.disabled(!enabled)
    }
}

struct HarmonyCircleControl: View {
    let chords: [HarmonyChord]
    let active: HarmonyChord?
    let accent: Color
    let color: (HarmonyChord) -> Color
    let onChoose: (HarmonyChord) -> Void
    let onRelease: () -> Void
    let harmonyEnabled: Bool
    var body: some View {
        GeometryReader { geometry in
            let diameter = min(geometry.size.width,geometry.size.height)
            ZStack {
                ForEach([0.19,0.39],id:\.self) { radius in
                    Circle().stroke(accent.opacity(0.13),lineWidth:0.8)
                        .frame(width:diameter*radius*2,height:diameter*radius*2)
                }
                ForEach(Array(chords.enumerated()),id:\.offset) { index,chord in
                    let angle = [-210.0,-90,30][index%3] * .pi/180
                    let radius = diameter*(index < 3 ? 0.39 : 0.19)
                    let size = index < 3 ? min(54.0,max(44.0,diameter*0.17)) : 44.0
                    let selected = active?.rootPitchClass == chord.rootPitchClass && active?.minor == chord.minor
                    Button { onChoose(chord) } label: {
                        ZStack {
                            Circle().fill(color(chord).opacity(selected ? 0.23 : 0.06))
                            Circle().strokeBorder(color(chord).opacity(selected ? 0.95 : 0.56),lineWidth:selected ? 1.7 : 1)
                            Text(chord.label).font(.system(size:index < 3 ? 18 : 15,weight:.regular,design:.serif)).italic()
                                .lineLimit(1).minimumScaleFactor(0.7).padding(6)
                                .foregroundStyle(color(chord).opacity(selected ? 1 : 0.8))
                        }.frame(width:size,height:size)
                            .shadow(color:color(chord).opacity(selected ? 0.22 : 0),radius:10)
                    }.buttonStyle(.plain)
                        .position(x:diameter/2+cos(angle)*radius,y:diameter/2+sin(angle)*radius)
                        .accessibilityIdentifier("harmony.chord.\(index)")
                        .accessibilityLabel("\(chord.label), \(chord.minor ? "minor" : "major")")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Button(action:onRelease) {
                    Image(systemName:"xmark").font(.system(size:15,weight:.ultraLight))
                        .foregroundStyle(accent.opacity(harmonyEnabled ? 0.65 : 0.2)).frame(width:44,height:44)
                }.position(x:diameter/2,y:diameter/2)
                    .disabled(!harmonyEnabled)
                    .accessibilityIdentifier("harmony.off")
                    .accessibilityLabel("Release harmony and keep its loop")
            }.frame(width:diameter,height:diameter)
        }
    }
}

/// The inner orbit holds performed events in time, never a decorative chord
/// diagram. Its compact radius leaves a clear lane for the outside playhead.
struct HarmonyOrbit: View {
    @ObservedObject var model: InstrumentModel
    var navigation = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let record = Color(red:1,green:0.32,blue:0.26)
    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width,geometry.size.height)
            let center = side/2
            let radius = side*0.26
            // The navigation badge is the same orbit folded inward. Its clock
            // shares the event circle; opening harmony lets that clock bloom out.
            let outer = side*(navigation ? 0.26 : 0.43)
            let markers = HarmonyEventLayout.markers(events:model.harmonyEvents,duration:model.harmonyTimelineDuration)
            let ink = model.harmonyRecording ? record : model.accent
            ZStack {
                Circle().fill(RadialGradient(colors:[model.accent.opacity(0.11),.clear],center:.center,startRadius:0,endRadius:outer*1.1))
                    .frame(width:outer*2.2,height:outer*2.2)
                    .opacity(navigation ? 0.65 : 1)
                Circle().stroke(model.accent.opacity(0.3),lineWidth:0.8)
                    .frame(width:radius*2,height:radius*2)
                Group {
                    Circle().stroke(ink.opacity(model.harmonyArmed ? 0.7 : 0.15),style:StrokeStyle(lineWidth:model.harmonyRecording ? 2.5 : 1.8,dash:model.harmonyArmed ? [3,4] : []))
                        .frame(width:outer*2,height:outer*2)
                    if model.harmonyManipulation?.gain != nil && !navigation {
                        Circle().trim(from:0,to:min(1,max(0,model.harmonyGain)))
                            .stroke(ink,style:StrokeStyle(lineWidth:3,lineCap:.round))
                            .rotationEffect(.degrees(-90)).frame(width:outer*2,height:outer*2)
                    } else if model.harmonyOccupied || model.harmonyRecording {
                        Circle().trim(from:0,to:min(1,max(0,model.harmonyPosition)))
                            .stroke(ink,style:StrokeStyle(lineWidth:2.2,lineCap:.round))
                            .rotationEffect(.degrees(-90)).frame(width:outer*2,height:outer*2)
                        Circle().fill(ink).frame(width:5,height:5)
                            .shadow(color:ink.opacity(0.5),radius:4)
                            .position(orbitPoint(model.harmonyPosition,radius:outer,center:center))
                    }
                }
                if let manipulation = model.harmonyManipulation, !navigation {
                    Image(systemName:manipulation.gain != nil ? (model.harmonyGain < 0.01 ? "speaker.slash" : "speaker.wave.2") : (model.harmonyMuted ? "speaker.wave.2" : "speaker.slash"))
                        .font(.system(size:15,weight:.light)).foregroundStyle(model.accent)
                } else {
                    Text(model.activeHarmony?.label ?? model.baseKeyLabel)
                        .font(.system(size:16,weight:.regular,design:.serif)).italic()
                        .foregroundStyle(model.accent.opacity(model.harmonyMuted ? 0.4 : 0.85))
                        .frame(width:32).lineLimit(1).minimumScaleFactor(0.6)
                }
                ForEach(markers,id:\.eventIndex) { marker in
                    HarmonyOrbitMarker(marker:marker,color:model.harmonyColor(model.harmonyEvents[marker.eventIndex].chord),
                                       side:Double(side),eventCount:markers.count,
                                       upcoming:model.harmonyNextEventIndex == marker.eventIndex && model.harmonyPlaying,
                                       muted:model.harmonyMuted,navigation:navigation)
                }
                if model.harmonyMuted && !navigation {
                    Image(systemName:"speaker.slash").font(.system(size:11,weight:.light))
                        .foregroundStyle(model.accent.opacity(0.7)).offset(y:outer-8)
                }
            }.frame(width:side,height:side)
        }
        .animation(reduceMotion ? nil : .spring(response:0.38,dampingFraction:0.78),value:navigation)
        .sensoryFeedback(.impact(weight:.light,intensity:0.65),trigger:navigation)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
    private func orbitPoint(_ fraction:Double,radius:Double,center:Double) -> CGPoint {
        let angle = fraction * .pi*2 - .pi/2
        return CGPoint(x:center+cos(angle)*radius,y:center+sin(angle)*radius)
    }
}

/// Exact time lives on the outside tick. Crowded chord badges fan gently along
/// the one inner orbit, with a leader connecting each badge to its true moment.
private struct HarmonyOrbitMarker: View {
    let marker: HarmonyEventMarker
    let color: Color
    let side: Double
    let eventCount: Int
    let upcoming: Bool
    let muted: Bool
    let navigation: Bool
    private var opacity: Double { muted ? 0.4 : 1 }
    private func point(_ phase:Double,_ radius:Double) -> CGPoint {
        let angle = phase*Double.pi*2-Double.pi/2
        return CGPoint(x:side/2+cos(angle)*radius,y:side/2+sin(angle)*radius)
    }
    var body: some View {
        let badge = point(marker.badgePhase,side*0.26)
        let tickStart = point(marker.anchorPhase,side*(navigation ? 0.26 : 0.385))
        let tickEnd = point(marker.anchorPhase,side*(navigation ? 0.26 : 0.45))
        let badgeRadius = min(side*0.072,side*0.26*sin(Double.pi/max(3,Double(eventCount)))*0.82)
        ZStack {
            Path { path in path.move(to:badge); path.addLine(to:tickStart) }
                .stroke(color.opacity((navigation ? 0 : upcoming ? 0.62 : 0.28)*opacity),lineWidth:upcoming ? 1 : 0.7)
            Path { path in path.move(to:tickStart); path.addLine(to:tickEnd) }
                .stroke(color.opacity((navigation ? 0 : upcoming ? 1 : 0.72)*opacity),style:StrokeStyle(lineWidth:upcoming ? 2 : 1.1,lineCap:.round))
            Circle().fill(Color(red:0.05,green:0.065,blue:0.05))
                .overlay(Circle().fill(color.opacity(upcoming ? 0.24 : 0.12)))
                .overlay(Circle().strokeBorder(color.opacity((upcoming ? 1 : 0.82)*opacity),lineWidth:upcoming ? 1.8 : 1.2))
                .frame(width:badgeRadius*2,height:badgeRadius*2)
                .shadow(color:color.opacity(upcoming ? 0.25 : 0),radius:5)
                .position(badge)
        }.frame(width:side,height:side).zIndex(upcoming ? 1 : 0)
    }
}

struct HarmonyLoopControls: View {
    @ObservedObject var model: InstrumentModel
    let enabled: Bool
    var navigation = false
    var navigationValue = ""
    var onNavigate: () -> Void = {}
    private var accessibilityValue: String {
        let state = model.harmonyRecording ? "Recording harmony" : model.harmonyArmed ? "Choose a chord" : model.harmonyOccupied ? "Harmony loop" : "Tap and choose chords"
        return "\(state); chord \(model.activeHarmony?.label ?? model.baseKeyLabel); changes: \(model.harmonyEvents.count)"
    }
    var body: some View {
        ZStack {
            HarmonyOrbit(model:model,navigation:navigation).frame(width:112,height:112)
                .overlay {
                    if navigation {
                        Button(action:onNavigate) { Color.clear.frame(width:112,height:112).contentShape(Circle()) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("harmony.current").accessibilityLabel("Open harmony")
                            .accessibilityValue(navigationValue)
                    } else {
                        LoopSlotTouch(slot:4,enabled:enabled,
                            value:accessibilityValue,
                            gain:model.harmonyGain,deletable:model.harmonyOccupied,
                            onGain:{ _,value in model.harmonyGain = value },onManipulation:{ _,value in model.harmonyManipulation = value },
                            onDown:{ _ in },onTap:{ _ in model.harmonyTap() },
                            onDelete:{ _ in model.deleteHarmony() },onDoubleTap:{ _ in model.doubleTapHarmony() },onMute:{ _ in model.muteHarmony() })
                    }
                }
            if !navigation { HStack {
                Button { model.harmonyArpeggio.toggle() } label: {
                    Image(systemName:model.harmonyArpeggio ? "waveform.path" : "water.waves")
                        .font(.system(size:21,weight:.light)).foregroundStyle(model.accent.opacity(0.8)).frame(width:44,height:44)
                }.accessibilityIdentifier("harmony.style")
                    .accessibilityLabel(model.harmonyArpeggio ? "Arpeggio; switch to pad" : "Pad; switch to arpeggio")
                Spacer()
            } }
        }.frame(maxWidth:.infinity).disabled(!enabled)
    }
}
