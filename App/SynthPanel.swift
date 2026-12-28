import SwiftUI

/// Named factory sounds sit above the symbolic sound-design controls.
struct SynthPanel: View {
    @ObservedObject var model: InstrumentModel
    @Binding var patch: SynthPatch
    /// Context selects a dedicated layout and its own persistent patch.
    var arpeggio: Binding<Bool>? = nil
    var gain: Binding<Double>? = nil
    var motion: Binding<HarmonyMotion>? = nil
    let onAudition: () -> Void
    let onStopAudition: () -> Void
    @Environment(\.dismiss) private var dismiss
    private let amber = Color(red: 0.94, green: 0.67, blue: 0.32)
    private let mint = Color(red: 0.40, green: 0.81, blue: 0.74)
    @State private var auditioning = false
    @State private var saving = false
    @State private var replacement: Int?
    @State private var advanced = false
    @State private var browsing = false
    @State private var previousSound = SynthPatch()

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    Image(systemName: arpeggio == nil ? "waveform.path" : "circle.hexagongrid").font(.title2).foregroundStyle(amber)
                        .accessibilityHidden(true)
                    Spacer()
                    Button { advanced.toggle() } label: {
                        Image(systemName: "slider.horizontal.3")
                            .frame(width: 44, height: 44)
                            .foregroundStyle(advanced ? mint : .white.opacity(0.65))
                            .background(advanced ? mint.opacity(0.12) : .clear, in: Circle())
                    }
                    .accessibilityLabel("Advanced sound controls")
                    .accessibilityIdentifier("synth.advanced")
                    .accessibilityAddTraits(advanced ? .isSelected : [])
                    Button { auditioning = false; onStopAudition(); patch = defaultPatch; resetMotion() } label: {
                        Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Reset synthesizer sound")
                    .accessibilityIdentifier("synth.reset")
                    Button { onStopAudition(); dismiss() } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Close synthesizer")
                    .accessibilityIdentifier("synth.close")
                }
                if let arpeggio, let gain { harmonyHeader(arpeggio, gain) }
                soundSelector
                presets
                if let motion { performance(motion) }
                SynthDiagram(patch: patch).frame(height: 50).foregroundStyle(amber).accessibilityHidden(true)
                if arpeggio == nil {
                    melodyControls
                } else {
                    HStack(spacing:14) {
                        knob(\.cutoff,"cutoff","Filter cutoff","line.3.horizontal.decrease",mint)
                        knob(\.attack,"attack","Attack","arrow.up.right",amber)
                        knob(arpeggio?.wrappedValue == true ? \.decay : \.release,
                             arpeggio?.wrappedValue == true ? "decay" : "release",
                             arpeggio?.wrappedValue == true ? "Step decay" : "Pad release","arrow.down.right",amber)
                    }
                    if advanced {
                        HStack(spacing:14) {
                            knob(\.waveform,"waveform","Waveform","waveform.path",amber)
                            knob(\.resonance,"resonance","Resonance","waveform.path.ecg",mint)
                            knob(\.filterEnvelope,"filterEnvelope","Filter envelope","line.diagonal.arrow",mint)
                        }
                    }
                    if advanced && arpeggio?.wrappedValue == false {
                        HStack(spacing:14) {
                            knob(\.detune,"detune","Oscillator detune","waveform.path.ecg",amber)
                            knob(\.modulationRate,"modulationRate","Filter modulation speed","speedometer",mint)
                            knob(\.modulation,"modulation","Filter modulation depth","water.waves",mint)
                        }
                    }
                }
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 30)
        }
        .background(Color(red: 0.047, green: 0.057, blue: 0.061))
        .foregroundStyle(Color.white.opacity(0.8))
        .onDisappear { onStopAudition() }
        .accessibilityIdentifier("synth.panel")
        .sheet(isPresented: $browsing, onDismiss: onStopAudition) {
            soundList
        }
    }

    private var roleTitle: String {
        switch model.soundRole {
        case .arp: return "Arpeggio"
        default: return model.soundRole.rawValue.capitalized
        }
    }

    private func previewSelection() {
        saving = false
        auditioning = false
        model.previewFactorySound()
    }

    private var soundSelector: some View {
        let sound = model.factorySound
        return HStack(spacing: 0) {
            stepButton(false)
            Button {
                auditioning = false
                saving = false
                onStopAudition()
                previousSound = patch
                browsing = true
            } label: {
                VStack(spacing: 2) {
                    Text(roleTitle.uppercased()).font(.caption2.weight(.semibold))
                        .tracking(1.6).foregroundStyle(mint)
                    HStack(spacing: 5) {
                        Text(sound?.name ?? "Choose sound").font(.body.weight(.medium))
                            .lineLimit(1).minimumScaleFactor(0.75)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("factory.open")
            .accessibilityLabel(roleTitle + " sounds")
            .accessibilityValue(sound?.name ?? "Custom")
            stepButton(true)
        }
        .background(mint.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private func stepButton(_ forward: Bool) -> some View {
        Button {
            model.stepSound(forward: forward)
            previewSelection()
        } label: {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .frame(width: 44, height: 54).contentShape(Rectangle())
        }
        .accessibilityLabel(forward ? "Next sound" : "Previous sound")
        .accessibilityIdentifier(forward ? "factory.next" : "factory.previous")
    }

    private func category(_ vibe: SoundVibe) -> String {
        switch vibe {
        case .ambient: return "Ambient"
        case .analog: return "Vintage analog"
        case .tripHop: return "Trip hop"
        case .minimal: return "Neo-classical minimalism"
        }
    }

    private func orderedVibes(_ sounds: [FactorySound]) -> [SoundVibe] {
        sounds.reduce(into: []) { order, sound in
            if !order.contains(sound.vibe) { order.append(sound.vibe) }
        }
    }

    private var soundList: some View {
        let sounds = model.factorySounds
        return NavigationStack {
            List {
                ForEach(orderedVibes(sounds), id: \.rawValue) { vibe in
                    Section(category(vibe)) {
                        ForEach(sounds.filter { $0.vibe == vibe }, id: \.name) { sound in
                            let selected = sound.patch == patch
                            Button {
                                model.selectSound(sound)
                                previewSelection()
                            } label: {
                                HStack {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "waveform")
                                        .foregroundStyle(selected ? mint : amber)
                                        .frame(width: 26)
                                    Text(sound.name).foregroundStyle(selected ? mint : .white)
                                    Spacer()
                                }
                                .frame(minHeight: 36).contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("factory." + sound.name)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
            .navigationTitle(roleTitle + " · " + String(sounds.count))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { patch = previousSound; browsing = false }
                        .accessibilityIdentifier("factory.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { browsing = false }.accessibilityIdentifier("factory.done")
                }
            }
        }
        .tint(mint).preferredColorScheme(.dark)
    }

    private var presets: some View {
        let saved = model.presetSlots
        let current = model.currentPreset
        return HStack(spacing: 4) {
            Button { saving.toggle() } label: {
                Image(systemName: saving ? "xmark" : "square.and.arrow.down")
                    .frame(width: 44, height: 44)
                    .foregroundStyle(saving ? amber : mint)
            }
            .accessibilityLabel(saving ? "Cancel save" : "Save sound")
            .accessibilityHint("Choose a numbered slot to save this sound")
            .accessibilityIdentifier("synth.save")
            ForEach(SoundMemories<SynthPatch>.slots, id: \.self) { slot in
                let occupied = saved.contains(slot)
                let selected = slot == current
                Button {
                    if saving {
                        saving = false
                        if occupied { replacement = slot }
                        else { model.savePreset(slot) }
                    } else {
                        model.recallPreset(slot)
                        if auditioning { onAudition() }
                    }
                } label: {
                    Image(systemName: "\(slot).circle" + (occupied ? ".fill" : ""))
                        .font(.system(size: 23, weight: .light))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(saving ? amber : selected ? mint : .white.opacity(occupied ? 0.8 : 0.3))
                        .background((saving ? amber : mint).opacity(saving || selected ? 0.12 : 0),
                                    in: RoundedRectangle(cornerRadius: 12))
                }
                .disabled(!saving && !occupied)
                .accessibilityLabel(saving ? "Save to preset \(slot)" : "Preset \(slot)")
                .accessibilityIdentifier("synth.slot.\(slot)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .contextMenu {
                    if occupied {
                        Button("Clear preset \(slot)", systemImage: "trash", role: .destructive) {
                            model.removePreset(slot)
                            saving = false
                        }
                    }
                }
            }
        }
        .alert("Replace preset \(replacement ?? 0)?", isPresented: Binding(
            get: { replacement != nil }, set: { if !$0 { replacement = nil } }
        ), presenting: replacement) { slot in
            Button("Replace", role: .destructive) { model.savePreset(slot) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var melodyControls: some View {
        VStack(spacing:12) {
            HStack(spacing:14) {
                knob(\.waveform,"waveform","Oscillator shape","waveform.path",amber)
                knob(\.cutoff,"cutoff","Low pass filter cutoff","line.3.horizontal.decrease",mint)
                knob(\.sub,"sub","Sub oscillator","arrow.down.to.line",amber)
            }
            HStack(spacing:14) {
                knob(\.attack,"attack","Attack time","arrow.up.right",amber)
                knob(\.release,"release","Release time","arrow.down.right",amber)
                knob(\.echo,"echo","Stereo echo","dot.radiowaves.left.and.right",mint)
            }
            auditionButton
            if advanced {
                separator("slider.horizontal.3",mint)
                HStack(spacing:14) {
                    knob(\.detune,"detune","Oscillator detune","waveform.path.ecg",amber)
                    knob(\.resonance,"resonance","Filter resonance","waveform.path.ecg",mint)
                    knob(\.drive,"drive","Analog drive","flame",mint)
                }
                HStack(spacing:14) {
                    knob(\.filterEnvelope,"filterEnvelope","Filter envelope","line.diagonal.arrow",mint)
                    knob(\.modulationRate,"modulationRate","Filter modulation speed","speedometer",mint)
                        .disabled(patch.modulation == 0).opacity(patch.modulation == 0 ? 0.35 : 1)
                    knob(\.modulation,"modulation","Filter modulation depth","water.waves",mint)
                }
                HStack(spacing:14) {
                    knob(\.decay,"decay","Decay time","arrow.down.right",amber)
                    knob(\.sustain,"sustain","Sustain level","arrow.right",amber)
                    knob(\.mallet,"mallet","Mallet tone","tuningfork",mint)
                }
            }
        }
    }
    private func resetMotion() {
        guard let motion else { return }
        var p = motion.wrappedValue; let d = HarmonyMotion()
        if arpeggio?.wrappedValue == true { p.rate = d.rate; p.gate = d.gate; p.swing = d.swing; p.pattern = d.pattern; p.octaves = d.octaves }
        else { p.padMotion = d.padMotion; p.padRate = d.padRate; p.depth = d.depth; p.width = d.width }
        motion.wrappedValue = p
    }
    private func voiceButton(_ icon:String,selected:Bool,id:String,label:String,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:22)).frame(width:52,height:44)
                .foregroundStyle(selected ? amber : .white.opacity(0.35))
                .background(selected ? amber.opacity(0.10) : .clear,in:RoundedRectangle(cornerRadius:14))
                .overlay(alignment:.bottom) { if selected { Capsule().fill(amber).frame(width:16,height:2) } }
        }.accessibilityIdentifier(id).accessibilityLabel(label).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func motionKnob(_ binding:Binding<HarmonyMotion>,_ key:WritableKeyPath<HarmonyMotion,Double>,_ id:String,_ label:String,_ icon:String) -> some View {
        SynthKnob(value:Binding(get:{binding.wrappedValue[keyPath:key]},set:{binding.wrappedValue[keyPath:key] = $0}),
                  name:label,id:id,icon:icon,color:amber,onBegin:{ if !auditioning { onAudition() } },onEnd:{ if !auditioning { onStopAudition() } })
    }
    private func performance(_ binding:Binding<HarmonyMotion>) -> some View {
        VStack(spacing:12) {
            if arpeggio?.wrappedValue == true {
                HStack(spacing:6) {
                    ForEach(ArpeggioPattern.allCases,id:\.rawValue) { pattern in
                        Button { binding.wrappedValue.pattern = pattern } label: {
                            PatternGlyph(pattern:pattern).stroke(amber.opacity(binding.wrappedValue.pattern == pattern ? 1 : 0.35),style:StrokeStyle(lineWidth:2,lineCap:.round,lineJoin:.round))
                                .frame(width:38,height:23).frame(maxWidth:.infinity,minHeight:44)
                                .background(binding.wrappedValue.pattern == pattern ? amber.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:12))
                        }.accessibilityLabel(["Up","Down","Up and down","Outside in"][pattern.rawValue])
                            .accessibilityIdentifier("arp.pattern.\(pattern.rawValue)")
                            .accessibilityAddTraits(binding.wrappedValue.pattern == pattern ? .isSelected : [])
                    }
                }
                HStack(spacing:14) {
                    motionKnob(binding,\.rate,"arp.rate","Arpeggio speed","speedometer")
                    motionKnob(binding,\.gate,"arp.gate","Arpeggio gate","arrow.left.and.right")
                    motionKnob(binding,\.swing,"arp.swing","Arpeggio swing","metronome")
                }
                HStack {
                    ForEach(1...3,id:\.self) { count in
                        Button { binding.wrappedValue.octaves = count } label: {
                            VStack(spacing:4) { ForEach(0..<count,id:\.self) { _ in Capsule().frame(width:22,height:2) } }
                                .frame(maxWidth:.infinity,minHeight:44)
                                .foregroundStyle(binding.wrappedValue.octaves == count ? amber : .white.opacity(0.3))
                                .background(binding.wrappedValue.octaves == count ? amber.opacity(0.10) : .clear,in:RoundedRectangle(cornerRadius:12))
                        }.accessibilityIdentifier("arp.octaves.\(count)").accessibilityLabel("Range: \(count) octaves")
                            .accessibilityAddTraits(binding.wrappedValue.octaves == count ? .isSelected : [])
                    }
                    auditionButton
                }
            } else {
                HStack(spacing:12) {
                    ForEach(PadMotion.allCases,id:\.rawValue) { style in
                        voiceButton(["minus","water.waves","waveform.path.ecg"][style.rawValue],selected:binding.wrappedValue.padMotion == style,
                                    id:"pad.motion.\(style.rawValue)",label:["Steady pad","Breathing pad","Pulsing pad"][style.rawValue]) { binding.wrappedValue.padMotion = style }
                    }
                    auditionButton
                }
                HStack(spacing:14) {
                    if binding.wrappedValue.padMotion != .sustained {
                        motionKnob(binding,\.padRate,"pad.rate","Pad pulse speed","speedometer")
                        motionKnob(binding,\.depth,"pad.depth","Pad pulse depth","water.waves")
                    }
                    motionKnob(binding,\.width,"pad.width","Pad stereo width","arrow.left.and.right")
                }
            }
            separator("slider.horizontal.3",mint)
        }
    }
    private var defaultPatch: SynthPatch {
        guard let arpeggio else { return SynthPatch() }
        return arpeggio.wrappedValue ? .harmonyArpeggio : .harmonyPad
    }
    /// Which harmony voice is being shaped, and how loud it sits under the melody.
    private func harmonyHeader(_ arpeggio: Binding<Bool>, _ gain: Binding<Double>) -> some View {
        HStack(spacing: 14) {
            ForEach([false, true], id: \.self) { arp in
                Button { auditioning = false; onStopAudition(); arpeggio.wrappedValue = arp } label: {
                    Image(systemName: arp ? "waveform.path" : "water.waves")
                        .font(.system(size: 20, weight: arpeggio.wrappedValue == arp ? .regular : .ultraLight))
                        .foregroundStyle(arpeggio.wrappedValue == arp ? amber : Color.white.opacity(0.32))
                        .frame(width: 44, height: 44)
                }
                .accessibilityIdentifier(arp ? "harmony.sound.arpeggio" : "harmony.sound.pad")
                .accessibilityLabel(arp ? "Arpeggio" : "Pad")
                .accessibilityAddTraits(arpeggio.wrappedValue == arp ? .isSelected : [])
            }
            Image(systemName: "speaker.wave.2").foregroundStyle(mint.opacity(0.8)).accessibilityHidden(true)
            Slider(value: gain, in: 0...1).tint(mint)
                .accessibilityIdentifier("harmony.volume").accessibilityLabel("Harmony volume")
        }
    }
    private func separator(_ icon: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            Rectangle().fill(color.opacity(0.17)).frame(height: 1)
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(color.opacity(0.6))
            Rectangle().fill(color.opacity(0.17)).frame(height: 1)
        }.accessibilityHidden(true)
    }
    private func knob(_ key: WritableKeyPath<SynthPatch, Double>, _ id: String,
                      _ name: String, _ icon: String, _ color: Color) -> some View {
        SynthKnob(value: Binding(get: { patch[keyPath: key] }, set: { patch[keyPath: key] = $0 }),
                  name: name, id: id, icon: icon, color: color,
                  onBegin: { if !auditioning { onAudition() } },
                  onEnd: { if !auditioning { onStopAudition() } })
        .frame(maxWidth: .infinity)
    }
    private var auditionButton: some View {
        Button {
            auditioning.toggle()
            if auditioning { onAudition() } else { onStopAudition() }
        } label: {
            Circle().fill(amber.opacity(auditioning ? 0.23 : 0.06))
                .overlay(Circle().stroke(amber.opacity(auditioning ? 0.9 : 0.32),lineWidth:1))
                .overlay(Image(systemName:auditioning ? "stop.fill" : "play.fill").font(.system(size:18)).foregroundStyle(amber))
                .frame(width:52,height:52).frame(maxWidth:.infinity,minHeight:58)
        }
        .accessibilityLabel("Audition synthesizer")
        .accessibilityValue(auditioning ? "Playing" : "Stopped")
        .accessibilityIdentifier("synth.audition")
    }

}

private struct SynthKnob: View {
    @Binding var value: Double
    let name: String
    let id: String
    let icon: String
    let color: Color
    let onBegin: () -> Void
    let onEnd: () -> Void
    @State private var dragStart: Double?
    @State private var accessibleStop: Task<Void, Never>?
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                ForEach(0..<11) { tick in
                    Capsule().fill(color.opacity(0.22)).frame(width: 1, height: 4)
                        .offset(y: -35).rotationEffect(.degrees(-135 + Double(tick) * 27))
                }
                Circle().trim(from: 0, to: 0.75)
                    .stroke(color.opacity(0.17), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135)).frame(width: 65, height: 65)
                Circle().trim(from: 0, to: min(1, max(0, value)) * 0.75)
                    .stroke(color.opacity(0.82), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135)).frame(width: 65, height: 65)
                Circle().fill(LinearGradient(colors: [Color(white: 0.23), Color(white: 0.065)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(Circle().stroke(.white.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(0.5), radius: 5, y: 4)
                    .frame(width: 54, height: 54)
                Capsule().fill(color).frame(width: 3, height: 12).offset(y: -17)
                    .rotationEffect(.degrees(-135 + value * 270))
            }.frame(width: 80, height: 76)
            Image(systemName: icon).font(.system(size: 15, weight: .light)).foregroundStyle(color.opacity(0.8))
                .frame(height: 18)
        }
        .frame(maxWidth: .infinity).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            if dragStart == nil { dragStart = value; accessibleStop?.cancel(); onBegin() }
            value = min(1, max(0, (dragStart ?? value) - Double(drag.translation.height) / 180
                               + Double(drag.translation.width) / 360))
        }.onEnded { _ in dragStart = nil; onEnd() })
        .onDisappear { accessibleStop?.cancel(); if dragStart != nil { onEnd() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(1, value + 0.04)
            case .decrement: value = max(0, value - 0.04)
            @unknown default: return
            }
            accessibleStop?.cancel(); onBegin()
            accessibleStop = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { onEnd() }
            }
        }
        .accessibilityIdentifier("synth.\(id)")
    }
}

private struct SynthDiagram: View {
    let patch: SynthPatch
    var body: some View {
        Canvas { context, size in
            var signal = Path()
            for i in 0...180 {
                let x = Double(i) / 180
                let phase = (x * 3).truncatingRemainder(dividingBy: 1)
                let triangle = 1 - 4 * abs(phase - 0.5)
                let saw = 2 * phase - 1, pulse = phase < 0.5 ? 1.0 : -1.0
                let y = patch.waveform < 0.5 ? triangle * (1 - patch.waveform * 2) + saw * patch.waveform * 2
                    : saw * (2 - patch.waveform * 2) + pulse * (patch.waveform * 2 - 1)
                let point = CGPoint(x: x * size.width * 0.40, y: size.height * (0.5 - y * 0.3))
                if i == 0 { signal.move(to: point) } else { signal.addLine(to: point) }
            }
            context.stroke(signal, with: .foreground, style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
            var envelope = Path()
            let left = size.width * 0.58, width = size.width * 0.42, bottom = size.height * 0.8
            envelope.move(to: CGPoint(x: left, y: bottom))
            let peak = 0.1 + patch.attack * 0.17
            envelope.addLine(to: CGPoint(x: left + width * peak, y: size.height * 0.2))
            envelope.addLine(to: CGPoint(x: left + width * (peak + 0.08 + patch.decay * 0.30), y: bottom - size.height * patch.sustain * 0.6))
            envelope.addLine(to: CGPoint(x: left + width * 0.7, y: bottom - size.height * patch.sustain * 0.6))
            envelope.addLine(to: CGPoint(x: left + width * (0.8 + patch.release * 0.2), y: bottom))
            context.stroke(envelope, with: .foreground, style: StrokeStyle(lineWidth: 1.3, lineJoin: .round))
        }
    }
}

private struct PatternGlyph: Shape {
    let pattern: ArpeggioPattern
    func path(in rect:CGRect) -> Path {
        var settings = HarmonyMotion(); settings.pattern = pattern
        let count = pattern == .upDown ? 7 : 4
        var p = Path()
        for i in 0..<count {
            let point = CGPoint(x:rect.minX+rect.width*Double(i)/Double(count-1),y:rect.maxY-rect.height*Double(settings.tone(at:i))/3)
            if i == 0 { p.move(to:point) } else { p.addLine(to:point) }
        }
        return p
    }
}
