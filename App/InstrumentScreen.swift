import AVFoundation
import Combine
import SwiftUI

private let ivory = Color(red:0.93,green:0.9,blue:0.84)
private let ink = Color(red:0.034,green:0.041,blue:0.05)
private let recordInk = Color(red:1,green:0.32,blue:0.26)

struct InstrumentScreen: View {
    @StateObject private var model = InstrumentModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settings = false
    @State private var synth = false
    @State private var soundHint: String?
    @State private var library = false
    @State private var libraryRequested = false
    @State private var playingFrame = CGRect.zero
    @State private var loopsFrame = CGRect.zero
    private let timer = Timer.publish(every:1.0/30,on:.main,in:.common).autoconnect()
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ink.ignoresSafeArea()
                if model.harmonyInstrument && model.phase == .play {
                    HarmonySurface(model:model,enabled:!settings && !synth && !library && scenePhase == .active)
                        .padding(.top,86).padding(.bottom,128)
                } else {
                    TouchSurface(model:model,enabled:!settings && !synth && !library && scenePhase == .active)
                        .background { traces }
                        .overlay { guidance.allowsHitTesting(false) }
                        .onGeometryChange(for:CGRect.self) { $0.frame(in:.named("instrument")) } action: {
                            playingFrame = $0; updateMemoryBoundary()
                        }
                        .padding(.top,86).padding(.bottom,model.phase == .play ? 96 : 80)
                }
                VStack(spacing:0) {
                    // Reserved strip: the recording indicator never moves a control.
                    ZStack { if model.recording >= 0 || model.harmonyRecording { recordingDot } }.frame(height:14)
                    top.overlay(alignment: .bottom) {
                        if let hint = soundHint {
                            Text(hint).font(.subheadline.weight(.medium))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(ink.opacity(0.82), in: Capsule())
                                .offset(y: 32).allowsHitTesting(false)
                                .task(id: hint) {
                                    try? await Task.sleep(for: .milliseconds(1200))
                                    if !Task.isCancelled { soundHint = nil }
                                }
                        }
                    }
                    Spacer(minLength:0)
                    if model.phase == .play {
                        loopControls.onGeometryChange(for:CGRect.self) { $0.frame(in:.named("instrument")) } action: {
                            loopsFrame = $0; updateMemoryBoundary()
                        }
                    } else { setupBottom }
                }.padding(.horizontal,18).padding(.top,4).padding(.bottom,12)
            }
        }
        .coordinateSpace(name:"instrument")
        .onChange(of:model.phase) { _,_ in updateMemoryBoundary() }
        .foregroundStyle(ivory).statusBarHidden().persistentSystemOverlays(.hidden)
        .sheet(isPresented: $settings, onDismiss: openLibraryIfRequested) { soundSheet }
        .sheet(isPresented:$synth) { synthSheet }
        .sheet(isPresented: $library, onDismiss: model.closePerformanceLibrary) {
            PerformanceLibraryView(library: model.performanceLibrary, suggestionDuration: model.performanceSuggestion,
                                   save: model.savePerformance, restore: model.restorePerformanceIdea)
        }
        .onChange(of:synth) { _,open in if open { model.openingSettings() } else { model.endSynthAudition(); model.closingSettings() } }
        .onChange(of:settings) { _,open in
            if open { model.openingSettings() }
            else if !libraryRequested {
                if model.phase == .play { model.stopPreview() }
                model.closingSettings()
            }
        }
        .onChange(of:scenePhase) { _,phase in
            if phase == .active { model.activate() }
            else { model.leaveForeground(background:phase == .background) }
        }
        .onReceive(timer) { _ in model.tick() }
        .onAppear { model.activate() }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { note in
            model.handleAudioInterruption(note)
        }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification)) { note in
            model.handleAudioRouteChange(note)
        }
    }

    private func openLibraryIfRequested() {
        guard libraryRequested else { return }
        libraryRequested = false
        model.openPerformanceLibrary()
        library = true
    }

    private func updateMemoryBoundary() {
        if !playingFrame.isEmpty {
            model.surfaceSize = SurfaceSize(width:playingFrame.width,height:playingFrame.height)
        }
        let bottom = model.phase == .play && !playingFrame.isEmpty && !loopsFrame.isEmpty
            ? max(0,loopsFrame.minY-playingFrame.minY-8) : nil
        model.setMemoryDrawingHeight(bottom.map(Double.init))
    }
    private var visualMask: some View {
        GeometryReader { bounds in
            Rectangle().frame(height:min(bounds.size.height,model.memoryDrawingHeight ?? bounds.size.height))
        }
    }
    private var recordingDot: some View {
        Circle().fill(recordInk).frame(width:9,height:9)
            .shadow(color:recordInk.opacity(0.65),radius:7)
            .accessibilityIdentifier("recording.indicator").accessibilityLabel("Recording loop")
    }

    /// Fixed geometry: the centre never moves when a label changes width.
    private var top: some View {
        // The demonstration keeps the real top row; only the harmony tab and
        // the sound button wait until it is closed.
        HStack(spacing:0) {
            synthButton.disabled(model.phase == .tutorial)
            Spacer(minLength:0)
            registerIndicator
            Spacer(minLength:0)
            if model.phase == .tutorial {
                icon("xmark",id:"tutorial.close",label:"Close demonstration") { model.closeTutorial() }
            } else {
                icon("slider.horizontal.3",id:"settings",label:"Key, mode, harmony and tempo") { settings = true }
                    .disabled(model.capturingLoop)
            }
        }.frame(height:62)
    }

    private var synthButton: some View {
        let saved = model.presetSlots
        let current = model.currentPreset
        return Button { if !model.capturingLoop { synth = true } } label: {
            Image(systemName: model.harmonyInstrument ? "dial.medium" : "waveform.path")
                .font(.system(size: 19, weight: .light))
                .foregroundStyle(model.accent.opacity(0.85))
                .frame(width: 44, height: 44)
                .overlay(alignment: .bottom) {
                    if !saved.isEmpty {
                        HStack(spacing: 4) {
                            ForEach(SoundMemories<SynthPatch>.slots, id: \.self) { slot in
                                Circle().fill(model.accent.opacity(current == slot ? 1 : saved.contains(slot) ? 0.45 : 0.12))
                                    .frame(width: 4, height: 4)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
        }
        .highPriorityGesture(DragGesture(minimumDistance: 12).onEnded { drag in
            let d = drag.translation
            guard abs(d.width) > abs(d.height) else { return }
            model.stepPreset(forward: d.width > 0)
            soundHint = model.factorySound?.name ?? model.currentPreset.map { "Preset \($0)" }
        })
        .accessibilityIdentifier("synth.open")
        .accessibilityLabel(model.harmonyInstrument ? "Harmony sound" : "Instrument sound")
        .accessibilityValue(current.map { "Preset \($0)" } ?? model.factorySound?.name ?? "Custom")
        .accessibilityHint("Swipe to switch sounds. Saved slots take priority.")
        .accessibilityAction(named: "Next preset") { model.stepPreset(forward: true) }
        .accessibilityAction(named: "Previous preset") { model.stepPreset(forward: false) }
    }

    private var registerIndicator: some View {
        RegisterSelector(selected:model.selectedRegister,upperOctave:model.upperOctave,
                         harmony:model.harmonyInstrument,accent:model.accent,onSelect:{ index in
                             withAnimation(reduceMotion ? nil : .easeInOut(duration:0.36)) { model.selectRegister(index) }
                         },harmonyTab:HarmonyTab(label:model.keyLabel,karaoke:model.harmonyKaraoke,active:model.harmonyInstrument,
                                                 accent:model.accent,value:harmonyNavigationValue,onOpen:{
                             guard model.phase == .play else { return }
                             withAnimation(reduceMotion ? nil : .easeInOut(duration:0.36)) { model.switchInstrument(.harmony) }
                         }))
            .frame(maxWidth:240)
    }

    private var traces: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            let marks = model.recentPerformance.marks()
            let memory = model.phase == .play ? model.performanceMemory : []
            Canvas { context, size in
                context.withCGContext {
                    PerformanceRenderer.draw(marks: marks, memory: memory, in: $0,
                                             surface: CGRect(origin: .zero, size: size),
                                             contactRadius: model.ruleConfiguration.repeatRadius / max(1, size.width))
                }
            }
        }.mask { visualMask }.allowsHitTesting(false).accessibilityHidden(true)
    }

    private var guidance: some View {
        ZStack {
            if model.phase == .tutorial {
                InstrumentTutorial(topic:model.stage,beat:model.tutorialBeat,active:model.cueActive,accent:model.accent,
                                   memoryNotes:model.tutorialMemoryNotes,ringDiameter:model.ruleConfiguration.repeatRadius*2,
                                   keyLabel:model.baseKeyLabel,chords:model.harmonyChoices,
                                   noteColour:{ model.harmonyColor(HarmonyChord(root:$0,minor:false)) },
                                   chordColour:model.harmonyColor)
            }
        }.mask { visualMask }.animation(.easeInOut(duration:0.18),value:model.cueActive)
    }
    private var setupBottom: some View {
        HStack {
            icon("chevron.left",id:"tutorial.previous",label:"Previous example") { model.tutorialPage(-1) }
            Spacer()
            HStack(spacing:4) {
                ForEach(0..<model.stageCount,id:\.self) { i in
                    Circle().fill(i <= model.stage ? model.accent : ivory.opacity(0.12))
                        .frame(width:i == model.stage ? 7 : 3,height:i == model.stage ? 7 : 3)
                }
            }.accessibilityElement(children:.ignore).accessibilityLabel("Step \(model.stage+1) of \(model.stageCount)")
            icon("speaker.wave.2",id:"tutorial.listen",label:"Replay demonstration") { model.playTutorial() }
            Spacer()
            icon("forward.end",id:"tutorial.next",label:"Next example") { model.tutorialPage(1) }
        }.frame(height:60)
    }
    private var loopControls: some View {
        VStack(spacing:0) {
        if !model.harmonyInstrument {
        // Swap bottom touch targets immediately: a fading harmony ring otherwise
        // intercepts taps intended for the newly visible transport.
        // The inner pair is lifted to make room for the transport.
        ZStack(alignment:.bottom) {
        HStack(alignment:.center,spacing:6) {
            ForEach(0..<4,id:\.self) { track in
                LoopSlotRing(waveform:model.recording == track ? model.liveWaveform : model.waveforms[track],
                             selected:model.selectedTrack == track,recording:model.recording == track,
                             muted:model.muted & (1 << track) != 0,
                             playbackPosition:model.melodyRunning && model.occupied & (1 << track) != 0 ? model.positions[track] : nil,
                             accent:model.accent,gain:model.gains[track],manipulation:model.manipulations[track])
                    .aspectRatio(1,contentMode:.fit)
                    .overlay(alignment:.center) {
                        if model.armed == track {
                            Image(systemName:"circle.dotted").font(.system(size:22,weight:.light))
                                .foregroundStyle(model.accent).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .overlay {
                        if model.occupied & (1 << track) != 0 && model.muted & (1 << track) != 0 {
                            Image(systemName:"speaker.slash").font(.system(size:16,weight:.light))
                                .foregroundStyle(model.accent.opacity(0.55)).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .overlay {
                        LoopSlotTouch(slot:track,enabled:!settings && !synth && !library && scenePhase == .active,value:model.slotValue(track),
                                      gain:model.gains[track],deletable:model.occupied & (1 << track) != 0,
                                      onGain:model.setLoopGain,onManipulation:model.updateManipulation,
                                      onDown:model.selectSlot,onTap:model.tapInstrumentSlot,
                                      onDelete:model.deleteSlot,onDoubleTap:model.doubleTapSlot,onMute:model.toggleSlotMute)
                    }
                    .offset(y:track == 0 || track == 3 ? 0 : -16)
            }
        }.frame(maxHeight:84)
        transportButton
        }.frame(height:104).transition(.identity)
        }
        if model.harmonyInstrument { transport.transition(.identity) }
        }
    }
    /// The harmonic control occupies one stable place. Its action is determined
    /// by the playing surface; navigation can never arm or alter the loop.
    private var transportButton: some View {
        Button { model.toggleTransport() } label: {
            Image(systemName:model.loopRunning ? "pause.fill" : "play.fill").font(.system(size:13,weight:.light))
                .foregroundStyle(model.accent.opacity(model.loopRunning ? 1 : 0.85)).frame(width:34,height:34)
                .background(Circle().strokeBorder(model.accent.opacity(0.35),lineWidth:1))
        }.buttonStyle(.plain)
            .disabled(!model.anyLoops).opacity(!model.anyLoops ? 0.25 : 1)
            .accessibilityIdentifier("transport").accessibilityLabel(model.loopRunning ? "Pause all loops" : "Play loops")
    }
    private var transport: some View {
        HarmonyLoopControls(model:model,enabled:!settings && !synth && !library && scenePhase == .active).frame(height:112)
    }
    private var harmonyNavigationValue: String {
        let chord = model.activeHarmony?.label ?? model.baseKeyLabel
        guard model.harmonyOccupied else { return chord }
        return "\(chord); position \(Int(model.harmonyPosition*100))%; changes: \(model.harmonyEvents.count)"
    }
    private var synthSheet: some View {
        SynthPanel(model:model,patch:model.harmonyInstrument
                        ? Binding(get:{model.harmonyPatch},set:{model.harmonyPatch = $0})
                        : Binding(get:{model.synthPatch},set:{model.synthPatch = $0}),
                   arpeggio:model.harmonyInstrument
                        ? Binding(get:{model.harmonyArpeggio},set:{model.harmonyArpeggio = $0}) : nil,
                   gain:model.harmonyInstrument
                        ? Binding(get:{model.harmonyGain},set:{model.harmonyGain = $0}) : nil,
                   motion:model.harmonyInstrument ? Binding(get:{model.harmonyMotion},set:{model.harmonyMotion = $0}) : nil,
                   onAudition:model.beginSynthAudition,onStopAudition:model.endSynthAudition)
            .presentationDragIndicator(.visible)
    }
    private var soundSheet: some View {
        VStack(spacing:18) {
            HStack {
                icon("speaker.wave.2",id:"sound.preview",label:"Preview current sound and mode") { model.previewSound() }
                Spacer()
                icon("square.stack", id: "performance.library", label: "Performance library") {
                    libraryRequested = true
                    settings = false
                }
                icon("xmark",id:"settings.done",label:"Close settings") { settings = false }
            }
            HStack {
                icon("chevron.left",id:"sound.root.previous",label:"Lower key by a semitone") { model.changeRoot(-1) }
                ZStack {
                    ForEach(0..<12,id:\.self) { i in
                        Circle().fill(i == model.tonicPitchClass ? model.accent : ivory.opacity(0.2))
                            .frame(width:i == model.tonicPitchClass ? 9 : 3,height:i == model.tonicPitchClass ? 9 : 3)
                            .offset(y:-21).rotationEffect(.degrees(Double(i)*30))
                    }
                    Text(model.baseKeyLabel).font(.system(size:18,weight:.light,design:.serif)).italic()
                        .lineLimit(1).minimumScaleFactor(0.75).frame(width:32)
                        .foregroundStyle(model.accent)
                }.frame(maxWidth:.infinity,minHeight:52).accessibilityElement(children:.ignore)
                    .accessibilityIdentifier("sound.root").accessibilityLabel("Key")
                    .accessibilityValue("\(model.baseKeyLabel), \(model.mode.accessibilityLabel)")
                icon("chevron.right",id:"sound.root.next",label:"Raise key by a semitone") { model.changeRoot(1) }
            }
            HStack {
                icon("chevron.left",id:"sound.mode.previous",label:"Previous mode") { model.changeMode(-1) }
                HStack(alignment:.bottom,spacing:8) {
                    ForEach(0..<12,id:\.self) { semitone in
                        Capsule().fill(model.mode.intervals.contains(semitone) ? model.accent : ivory.opacity(0.08))
                            .frame(width:5,height:model.mode.intervals.contains(semitone) ? 12+Double(semitone)*1.5 : 4)
                    }
                }.frame(maxWidth:.infinity,minHeight:44).accessibilityElement(children:.ignore)
                    .accessibilityIdentifier("sound.mode").accessibilityLabel("Mode").accessibilityValue(model.mode.accessibilityLabel)
                icon("chevron.right",id:"sound.mode.next",label:"Next mode") { model.changeMode(1) }
            }
            Divider().overlay(ivory.opacity(0.1))
            HStack {
                icon("chevron.left", id: "sound.followHarmony.off", label: "Turn off Follow harmony") {
                    model.followHarmony = false
                }
                .opacity(model.followHarmony ? 1 : 0.35)
                FollowHarmonyGlyph(enabled: model.followHarmony, accent: model.accent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("sound.followHarmony")
                    .accessibilityLabel("Follow harmony")
                    .accessibilityValue(model.followHarmony ? "On" : "Off")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: model.followHarmony = true
                        case .decrement: model.followHarmony = false
                        @unknown default: break
                        }
                    }
                icon("chevron.right", id: "sound.followHarmony.on", label: "Turn on Follow harmony") {
                    model.followHarmony = true
                }
                .opacity(model.followHarmony ? 0.35 : 1)
            }
            playbackSpeedControl
            HStack {
                icon("play.rectangle",id:"tutorial.open",label:"How to play") { settings = false; model.startTutorial() }
                Spacer()
                Link(destination:URL(string:"https://vibophone.com/privacy/")!) {
                    Image(systemName:"hand.raised").font(.system(size:19,weight:.light))
                        .foregroundStyle(ivory.opacity(0.72)).frame(width:44,height:44)
                }.accessibilityIdentifier("privacy.policy").accessibilityLabel("Privacy policy")
            }
        }.padding(24).presentationDetents([.height(440)]).presentationDragIndicator(.visible)
            .presentationBackground(Color(red:0.06,green:0.069,blue:0.079))
    }
    /// One centered deviation control: the middle is the performed speed.
    /// A small neutral detent makes returning by touch dependable.
    private var playbackSpeedControl: some View {
        HStack(spacing:10) {
            Image(systemName:"tortoise").font(.system(size:18,weight:.light))
                .frame(width:28).accessibilityHidden(true)
            ZStack {
                Capsule().fill(model.accent.opacity(0.6))
                    .frame(width:1.5,height:9).offset(y:12)
                    .allowsHitTesting(false).accessibilityHidden(true)
                Slider(value:Binding(get:{ model.playbackSpeedOffset },set:{ value in
                    model.playbackSpeedOffset = abs(value) < 0.035 ? 0 : value
                }),in:-1...1)
                    .tint(model.accent)
                    .accessibilityIdentifier("playback.speed")
                    .accessibilityLabel("Loop playback speed")
                    .accessibilityValue(playbackSpeedValue)
                    .accessibilityHint("The centre restores the original speed. Move left to slow down or right to speed up.")
                    .accessibilityAction(named:"Restore original speed") { model.playbackSpeedOffset = 0 }
            }.frame(minHeight:44)
            Image(systemName:"hare").font(.system(size:18,weight:.light))
                .frame(width:28).accessibilityHidden(true)
        }.foregroundStyle(model.accent.opacity(0.85))
    }
    private var playbackSpeedValue: String {
        let offset = model.playbackSpeedOffset
        let percent = Int((pow(2,offset)*100).rounded())
        if offset == 0 { return "Original speed, 100%" }
        return "\(offset < 0 ? "Slower" : "Faster"), \(percent)%"
    }
    private func icon(_ symbol: String,id: String,label: String,active: Bool? = nil,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:19,weight:.light))
                .foregroundStyle(model.accent.opacity(active == true ? 1 : 0.85)).frame(width:44,height:44)
        }.accessibilityIdentifier(id).accessibilityLabel(label)
    }
}

/// Three stacked chord notes, a link, then an ascending single-note line.
private struct FollowHarmonyGlyph: View {
    let enabled: Bool
    let accent: Color

    var body: some View {
        Canvas { context, size in
            let x = size.width / 2 - 59
            let y = size.height / 2
            let symbol = ivory.opacity(enabled ? 1 : 0.77)
            let link = enabled ? accent : ivory.opacity(0.48)

            func stroke(_ points: [CGPoint], color: Color, width: Double) {
                guard let first = points.first else { return }
                var path = Path()
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
                context.stroke(path, with: .color(color), style: .init(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            func head(_ dx: Double, _ dy: Double) {
                let rect = CGRect(x: x + dx - 4.4, y: y + dy - 3.4, width: 8.8, height: 6.8)
                context.fill(Path(ellipseIn: rect), with: .color(symbol))
            }

            stroke([CGPoint(x: x + 24, y: y + 11), CGPoint(x: x + 24, y: y - 18)], color: symbol, width: 1.7)
            for dy in [-6.0, 2, 10] { head(20, dy) }

            if enabled {
                context.fill(Path(ellipseIn: CGRect(x: x + 42, y: y - 16, width: 32, height: 32)),
                             with: .radialGradient(Gradient(colors: [accent.opacity(0.45), .clear]),
                                                   center: CGPoint(x: x + 58, y: y), startRadius: 2, endRadius: 16))
            }
            stroke([CGPoint(x: x + 51, y: y), CGPoint(x: x + 65, y: y)], color: link, width: 2)
            stroke([CGPoint(x: x + 58, y: y - 7), CGPoint(x: x + 58, y: y + 7)], color: link, width: 2)

            stroke([CGPoint(x: x + 79, y: y + 8), CGPoint(x: x + 92, y: y + 1), CGPoint(x: x + 106, y: y - 9)],
                   color: symbol.opacity(0.6), width: 1.5)
            head(79, 8)
            head(92, 1)
            head(106, -9)
        }
        .frame(width: 118, height: 42)
        .background(enabled ? accent.opacity(0.11) : ivory.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(enabled ? accent.opacity(0.7) : ivory.opacity(0.19), lineWidth: 1)
        }
    }
}

/// Three equally sized gestures share one outline. Octave motion stays inside
/// the selected segment, so it never competes with the musical surface.
private struct RegisterSelector: View {
    let selected: Int
    let upperOctave: Bool
    let harmony: Bool
    let accent: Color
    let onSelect: (Int) -> Void
    let harmonyTab: HarmonyTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing:0) {
            ForEach(0..<3,id:\.self) { register in
                RegisterTile(register:register,active:selected == register && !harmony,
                             raised:selected == register && !harmony && upperOctave,
                             harmony:harmony,accent:accent,onSelect:{ onSelect(register) })
            }
            harmonyTab
        }.background(accent.opacity(0.025),in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(accent.opacity(0.18),lineWidth:1))
            .animation(reduceMotion ? nil : .easeInOut(duration:0.25),value:upperOctave)
    }
}
/// The fourth tab: the key or chord now sounding, a ring of how far the
/// current chord has run, and the next chord in small. Chord karaoke.
private struct HarmonyTab: View {
    let label: String
    let karaoke: InstrumentModel.Karaoke?
    let active: Bool
    let accent: Color
    let value: String
    let onOpen: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func chord(_ text: String, lit: Bool) -> some View {
        Text(text).font(.system(size:14,weight:.light,design:.serif)).italic()
            .foregroundStyle(accent.opacity(lit ? 1 : 0.38)).lineLimit(1).minimumScaleFactor(0.7)
    }
    var body: some View {
        Button(action:onOpen) {
            ZStack {
                RoundedRectangle(cornerRadius:14).fill(accent.opacity(active ? 0.12 : 0))
                RoundedRectangle(cornerRadius:14).strokeBorder(accent.opacity(active ? 0.55 : 0),lineWidth:1)
                VStack(spacing:5) {
                    if let karaoke {
                        // The chord now sounding and the one after it, in one
                        // row; when the loop moves on, the next one slides in.
                        HStack(spacing:8) {
                            ForEach([(karaoke.current,karaoke.currentLabel,true),(karaoke.next,karaoke.nextLabel,false)],id:\.0) { item in
                                chord(item.1,lit:item.2).transition(.move(edge:.trailing).combined(with:.opacity))
                            }
                        }.animation(reduceMotion ? nil : .easeInOut(duration:0.4),value:karaoke.current)
                        // A plain level bar, like an indicator on an instrument.
                        GeometryReader { g in
                            ZStack(alignment:.leading) {
                                Capsule().fill(accent.opacity(0.18))
                                Capsule().fill(accent.opacity(0.9)).frame(width:g.size.width*karaoke.fraction)
                            }
                        }.frame(width:34,height:1.5)
                    } else {
                        chord(label,lit:true)
                    }
                }
            }.frame(maxWidth:.infinity,minHeight:48).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityIdentifier("harmony.current").accessibilityLabel("Open harmony").accessibilityValue(value)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}
private struct RegisterTile: View {
    let register: Int
    let active: Bool
    let raised: Bool
    let harmony: Bool
    let accent: Color
    let onSelect: () -> Void
    private var stateLabel: String {
        if harmony { return "Open instrument" }
        guard active else { return "Select register" }
        return raised ? "Upper octave" : "Normal octave"
    }
    var body: some View {
        Button(action:onSelect) { glyph }
            .buttonStyle(.plain)
            .accessibilityIdentifier("register.\(register)")
            .accessibilityLabel(["Bass","Tenor","Alto"][register])
            .accessibilityValue(stateLabel)
            .accessibilityHint(active ? "Tap again to switch octave" : "Tap to select the normal octave")
            .accessibilityAddTraits(active ? .isSelected : [])
    }
    private var glyph: some View {
        ZStack {
            RoundedRectangle(cornerRadius:14).fill(accent.opacity(active ? 0.12 : 0))
            RoundedRectangle(cornerRadius:14).strokeBorder(accent.opacity(active ? 0.55 : 0),lineWidth:1)
            RegisterWave(cycles:Double(register+1))
                .stroke(accent.opacity(active ? 1 : 0.48),style:StrokeStyle(lineWidth:1.9,lineCap:.round))
                .frame(width:32,height:12).offset(y:raised ? 3 : 0)
            if raised {
                OctaveLift().stroke(accent,style:StrokeStyle(lineWidth:1.3,lineCap:.round,lineJoin:.round))
                    .frame(width:13,height:8).offset(y:-14)
                OctaveMist(accent:accent)
            }
        }.frame(maxWidth:.infinity,minHeight:48).contentShape(Rectangle())
    }
}
private struct OctaveMist: View {
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval:1.0/20,paused:reduceMotion)) { timeline in
            let phase: Double = reduceMotion ? 0.5 : (sin(timeline.date.timeIntervalSinceReferenceDate * Double.pi*2/3.4)+1)/2
            VStack {
                Spacer()
                ZStack(alignment:.bottom) {
                    Ellipse().fill(accent.opacity(0.09+phase*0.045))
                        .frame(width:CGFloat(32+phase*8),height:CGFloat(14+phase*5)).blur(radius:6)
                    Capsule().fill(accent.opacity(0.82)).frame(width:28,height:1.5)
                }
            }.padding(.bottom,4)
        }.allowsHitTesting(false)
    }
}
private struct RegisterWave: Shape {
    let cycles: Double
    func path(in rect:CGRect) -> Path {
        Path { path in
            for step in 0...48 {
                let x = Double(step)/48
                let point = CGPoint(x:rect.minX+x*rect.width,y:rect.midY-sin(x * .pi*2*cycles)*rect.height*0.45)
                if step == 0 { path.move(to:point) } else { path.addLine(to:point) }
            }
        }
    }
}
private struct OctaveLift: Shape {
    func path(in rect:CGRect) -> Path {
        Path { p in
            p.move(to:CGPoint(x:rect.minX,y:rect.midY))
            p.addQuadCurve(to:CGPoint(x:rect.maxX,y:rect.minY),control:CGPoint(x:rect.midX,y:rect.maxY))
            p.move(to:CGPoint(x:rect.maxX-4,y:rect.minY))
            p.addLine(to:CGPoint(x:rect.maxX,y:rect.minY))
            p.addLine(to:CGPoint(x:rect.maxX,y:rect.minY+4))
        }
    }
}

/// A remembered note is a handful of embers drifting out from where the finger
/// was. Deterministic per note, so a repeat reinforces the same cluster.
