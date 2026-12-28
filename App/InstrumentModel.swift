import AVFoundation
import MediaPlayer
import SwiftUI
import Synchronization

private final class PlaybackSpeedControls: @unchecked Sendable {
    let rate = Atomic<Double>(1)
}

private final class PerformanceRecordControls: @unchecked Sendable {
    let enabled = Atomic<Bool>(false)
    let discontinuity = Atomic<Bool>(false)
}

private final class HarmonyOutputControls: @unchecked Sendable {
    let enabled = Atomic<Bool>(false)
    let sounding = Atomic<Bool>(false)
    let followMelody = Atomic<Bool>(false)
    let tonic = Atomic<Int>(9)
    let style = Atomic<Int>(0)
    let volume = Atomic<Float>(0.65)
    let preview = Atomic<UInt64>(0)
}

@MainActor private final class InstrumentLoopStorage {
    let controls = AudioControls()
    let url: URL
    var loop: LiveLooper?
    var saved: LoopSnapshot?
    var selectedTrack = 0
    var needsRecovery = false
    var snapshotDelivered = false
    var savedRevision = -1
    var lastFailure = 0
    var savingError = false
    var retrySaveAt = 0.0
    var saveTask: Task<Void,Never>?
    init(fileName:String) {
        let directory = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        url = directory.appendingPathComponent(fileName)
    }
}

@MainActor
final class InstrumentModel: ObservableObject {
    enum Phase { case tutorial, play }
    enum Instrument { case lead, harmony }
    @Published private(set) var instrument: Instrument = .lead
    var harmonyInstrument: Bool { instrument == .harmony }
    @Published private(set) var activeHarmony: HarmonyChord?
    private static let followHarmonyKey = "strangemusic.followHarmony.v4"
    @Published var followHarmony = false { didSet {
        harmonyOutput.followMelody.store(followHarmony,ordering:.releasing)
        UserDefaults.standard.set(followHarmony,forKey:Self.followHarmonyKey)
    } }
    @Published var harmonyArpeggio = false { didSet {
        harmonyOutput.style.store(harmonyArpeggio ? 1 : 0,ordering:.releasing)
        UserDefaults.standard.set(harmonyArpeggio,forKey:"strangemusic.harmony.arp.v3")
    } }
    @Published var harmonyGain = 0.65 { didSet { harmonyOutput.volume.store(Float(harmonyGain),ordering:.releasing); UserDefaults.standard.set(harmonyGain,forKey:"strangemusic.harmony.gain.v3"); UserDefaults.standard.set(harmonyGain,forKey:"v4.advanced.harmonyGain") } }
    @Published var harmonyArmed = false
    @Published var harmonyRecording = false
    @Published var harmonyOccupied = false
    @Published var harmonyPlaying = false
    @Published var harmonyMuted = false
    @Published var harmonyPosition = 0.0
    @Published var harmonyEvents: [HarmonyEvent] = []
    @Published var harmonyTimelineDuration = 0.0
    @Published var harmonyNextEventIndex: Int?
    @Published var harmonyManipulation: LoopSlotGesture.Feedback?
    @Published var gains = [Double](repeating:1,count:4)
    @Published var manipulations = [LoopSlotGesture.Feedback?](repeating:nil,count:4)
    @Published var harmonyMotion = HarmonyMotion() { didSet {
        AdvancedSettings.write(harmonyMotion.sanitized,prefix:"v4.advanced.motion")
        harmonySynth?.setMotion(harmonyMotion); harmonyPreview?.setMotion(harmonyMotion)
        if let data = try? JSONEncoder().encode(harmonyMotion.sanitized) { UserDefaults.standard.set(data,forKey:Self.motionKey) }
    } }
    private static let motionKey = "strangemusic.harmony.motion.v3"
    private var harmonyPreview: HarmonySynth?
    @Published var harmonyPadPatch = SynthPatch.harmonyPad { didSet { applyHarmonyPatch(.pad) } }
    @Published var harmonyArpPatch = SynthPatch.harmonyArpeggio { didSet { applyHarmonyPatch(.arpeggio) } }
    var harmonyPatch: SynthPatch {
        get { harmonyArpeggio ? harmonyArpPatch : harmonyPadPatch }
        set { if harmonyArpeggio { harmonyArpPatch = newValue } else { harmonyPadPatch = newValue } }
    }
    private static let harmonyPadKey = "strangemusic.harmony.pad.v3"
    private static let harmonyArpKey = "strangemusic.harmony.arp.patch.v3"
    private let harmonyOutput = HarmonyOutputControls()
    private var harmonyLoop: HarmonyLoop?
    private var harmonySynth: HarmonySynth?
    private var savedHarmony: HarmonyLoopSnapshot?
    private static let harmonyKey = "strangemusic.harmony.v3"
    private var harmonyCapturing = false
    var harmonyChoices: [HarmonyChord] { HarmonyCircle(tonic:tonicMIDI,mode:mode).chords }
    var baseKeyLabel: String { mode.keyLabel(tonicPitchClass:tonicPitchClass) }
    var harmonyIsEnabled: Bool { activeHarmony != nil }
    func harmonyColor(_ chord:HarmonyChord) -> Color {
        Color(hue:Double((chord.rootPitchClass*7)%12)/12,saturation:chord.minor ? 0.42 : 0.64,brightness:chord.minor ? 0.79 : 0.97)
    }
    /// Tonic triad of the selected mode, folded into the central octave.
    private var tonicTriad: [Int] { RegisterPitch.foldedChord(mode.chordNotes(tonic:tonicMIDI,function:.tonic,voices:3),tonic:tonicMIDI) }
    @Published var fingering = RuleFingering()
    @Published private(set) var ruleDecisions: [RuleFingering.Decision] = []
    @Published private var ruleClock = ProcessInfo.processInfo.systemUptime
    private static let rulesKey = "strangemusic.fingering.rules.v1"
    @Published private(set) var memoryDrawingHeight: Double?
    func setMemoryDrawingHeight(_ height: Double?) {
        if memoryDrawingHeight != height { memoryDrawingHeight = height }
        let boundary = height.map { $0-surfaceSize.height/2-fingering.configuration.repeatRadius }
        if fingering.memoryMaxY != boundary { fingering.memoryMaxY = boundary }
    }
    var ruleConfiguration: RuleFingering.Configuration { fingering.configuration }
    var ruleMemories: [RuleFingering.RememberedNote] { fingering.memories(at:ruleClock) }
    func surfacePoint(_ point: SurfacePoint) -> SurfacePoint {
        .init(0.5+point.x/max(1,surfaceSize.width),0.5+point.y/max(1,surfaceSize.height))
    }
    private func physicalPoint(_ point: SurfacePoint) -> SurfacePoint {
        .init((point.x-0.5)*surfaceSize.width,(point.y-0.5)*surfaceSize.height)
    }
    func updateRuleConfiguration(_ configuration: RuleFingering.Configuration) {
        releaseAll(clearFingering:false)
        fingering.configuration = configuration
        setMemoryDrawingHeight(memoryDrawingHeight)
        saveRules()
    }
    private func saveRules() {
        if let data = try? JSONEncoder().encode(fingering.configuration) { UserDefaults.standard.set(data,forKey:Self.rulesKey) }
    }
    private func rememberDecision(_ decision: RuleFingering.Decision) {
        ruleDecisions.append(decision)
        if ruleDecisions.count > 24 { ruleDecisions.removeFirst() }
    }
    struct Finger {
        var note: Int
        var point: SurfacePoint
    }
    @Published var phase: Phase = .play
    @Published var stage = 0
    @Published var tutorialBeat = 0
    @Published var armed = -1
    private var registerSelection = MelodicRegisterSelection()
    @Published private(set) var selectedRegister = 1
    @Published private(set) var upperOctave = false
    @Published var fingers: [Int: Finger] = [:]
    @Published var cueActive = false
    @Published var rejected = false
    @Published var audioError = false
    @Published var savingError = false
    var octave: Int { registerSelection.octave }
    @Published var lastNote = -1
    @Published var polyphony = 0
    @Published var loopRunning = false
    @Published var melodyRunning = false
    @Published var anyLoops = false
    @Published var occupied = 0
    @Published var muted = 0
    @Published var recording = -1
    @Published var selectedTrack = 0 { didSet { currentBank.selectedTrack = selectedTrack } }
    @Published var waveforms = [AudioWaveformSnapshot?](repeating:nil,count:4)
    @Published var liveWaveform: AudioWaveformSnapshot?
    @Published var durations = [Double](repeating:0,count:4)
    @Published var positions = [Double](repeating:0,count:4)
    @Published var playbackSpeedOffset = 0.0 { didSet {
        let safe = playbackSpeedOffset.isFinite ? min(1,max(-1,playbackSpeedOffset)) : 0
        if safe != playbackSpeedOffset { playbackSpeedOffset = safe; return }
        applyPlaybackSpeed()
        UserDefaults.standard.set(safe,forKey:Self.playbackSpeedKey)
    } }
    var playbackSpeed: Double { pow(2,playbackSpeedOffset) }
    private let playbackRateControl = PlaybackSpeedControls()
    private static let playbackSpeedKey = "strangemusic.playback.speed.v3"
    private func applyPlaybackSpeed() {
        playbackRateControl.rate.store(playbackSpeed,ordering:.releasing)
        harmonyLoop?.setCaptureRate(playbackSpeed,atTime:now)
        nowPlayingState = nil; updateNowPlaying()
    }
    private let registerSounds = RegisterSounds()
    @Published private var leadMemories: SoundMemories<SynthPatch>
    @Published private var harmonyMemories: SoundMemories<HarmonyPreset>

    private var harmonyPreset: HarmonyPreset {
        HarmonyPreset(pad: harmonyPadPatch, arp: harmonyArpPatch, motion: harmonyMotion, arpeggio: harmonyArpeggio)
    }
    var capturingLoop: Bool {
        recording >= 0 || armed >= 0 || harmonyCapturing
            || (looper?.recordingTrack ?? -1) >= 0 || (looper?.armedTrack ?? -1) >= 0
    }
    var presetSlots: [Int] { harmonyInstrument ? harmonyMemories.occupied : leadMemories.occupied }
    var currentPreset: Int? {
        harmonyInstrument ? harmonyMemories.active(for: harmonyPreset) : leadMemories.active(for: synthPatch)
    }
    func savePreset(_ slot: Int) {
        if harmonyInstrument { harmonyMemories.save(harmonyPreset, to: slot) }
        else { leadMemories.save(synthPatch, to: slot) }
    }
    func removePreset(_ slot: Int) {
        if harmonyInstrument { harmonyMemories.remove(slot) }
        else { leadMemories.remove(slot) }
    }
    func recallPreset(_ slot: Int) {
        if harmonyInstrument {
            guard let sound = harmonyMemories.recall(slot) else { return }
            harmonyPadPatch = sound.pad.sanitized
            harmonyArpPatch = sound.arp.sanitized
            harmonyMotion = sound.motion.sanitized
            harmonyArpeggio = sound.arpeggio
        } else if let sound = leadMemories.recall(slot) {
            synthPatch = sound.sanitized
        }
    }
    var soundRole: SoundRole {
        if harmonyInstrument { return harmonyArpeggio ? .arp : .pad }
        return [SoundRole.bass, .tenor, .alto][selectedRegister]
    }
    var factorySounds: [FactorySound] { FactorySound.all.filter { $0.role == soundRole } }
    var factorySound: FactorySound? {
        let patch = harmonyInstrument ? harmonyPatch : synthPatch
        return factorySounds.first { $0.patch == patch }
    }
    func selectSound(_ sound: FactorySound) {
        guard sound.role == soundRole else { return }
        if harmonyInstrument { harmonyPatch = sound.patch }
        else { synthPatch = sound.patch }
    }
    func stepSound(forward: Bool) {
        let sounds = factorySounds
        guard !sounds.isEmpty else { return }
        let patch = harmonyInstrument ? harmonyPatch : synthPatch
        let current = sounds.firstIndex { $0.patch == patch } ?? (forward ? -1 : 0)
        selectSound(sounds[(current + (forward ? 1 : -1) + sounds.count) % sounds.count])
    }
    func stepPreset(forward: Bool) {
        if presetSlots.isEmpty {
            stepSound(forward: forward)
            haptic.impactOccurred(intensity: 0.45)
            return
        }
        let slot = harmonyInstrument ? harmonyMemories.next(for: harmonyPreset, forward: forward)
                                     : leadMemories.next(for: synthPatch, forward: forward)
        guard let slot, slot != currentPreset else { return }
        recallPreset(slot)
        haptic.impactOccurred(intensity: 0.45)
    }

    @Published var synthPatch = SynthPatch() { didSet {
        AdvancedSettings.write(synthPatch.sanitized,prefix:"v4.advanced.lead")
        configure()
        if let data = try? JSONEncoder().encode(synthPatch.sanitized) { UserDefaults.standard.set(data,forKey:Self.synthKey) }
    } }
    @Published private(set) var tonicPitchClass = 9 { didSet { harmonyOutput.tonic.store(tonicPitchClass,ordering:.releasing) } }
    @Published private(set) var mode: MusicalMode = .major
    private let leadBank = InstrumentLoopStorage(fileName:"strange-session-v2.json")
    // Legacy strange-bass-session-v3.json and its patch preference stay untouched.
    private var currentBank: InstrumentLoopStorage { leadBank }
    private var controls: AudioControls { currentBank.controls }
    // Preview is mixed AFTER capture. Its releases and delay tail cannot enter a loop.
    private let previewControls = AudioControls()
    let performanceLibrary = PerformanceLibrary()
    let recentPerformance = RecentPerformance()
    @Published private(set) var performanceSuggestion: Double?
    private var frozenPerformance: FrozenPerformance?
    private var performanceRead: Task<FrozenPerformance?, Never>?
    private var workspaceMelody: LoopSnapshot?
    private var workspaceHarmony: HarmonyLoopSnapshot?
    private var performanceCapture: PerformanceCapture?
    private let performanceRecording = PerformanceRecordControls()
    private var performancePanelOpen = false
    private var performancePanelID: UUID?
    private var performanceResumeParts: BackgroundAudioPolicy.Parts = []
    private let engine = AVAudioEngine()
    private var backgrounded = false
    private var lifecycle = BackgroundAudioPolicy()
    private var backgroundService: Task<Void,Never>?
    private var remoteTargets: [(MPRemoteCommand,Any)] = []
    private var nowPlayingState: Int?
    private var source: AVAudioSourceNode?
    private var looper: LiveLooper? { currentBank.loop }
    private var sampleRate = 48000.0
    var surfaceSize = SurfaceSize(width:390,height:650)
    #if DEBUG
    private var testContactTask: Task<Void,Never>?
    private var testHarmonyTask: Task<Void,Never>?
    #endif
    private var cueTask: Task<Void,Never>?
    private let haptic = UIImpactFeedbackGenerator(style: .soft)
    private let notification = UINotificationFeedbackGenerator()
    private static let synthKey = "strangemusic.synth.v1"
    private static let settingsKey = "strangemusic.sound.v3"
    /// Older saves also carry `colour` and `assistance`; decoding ignores them.
    private struct Settings: Codable { var tonic: Int; var mode: MusicalMode }
    var now: Double { ProcessInfo.processInfo.systemUptime }
    var tonicMIDI: Int { 48+tonicPitchClass }
    var stageCount: Int { InstrumentTutorial.cycles.count }
    /// The instrument that was open when the demonstration started; the
    /// demonstration itself always plays on the melodic surface.
    private var instrumentBeforeTutorial: Instrument = .lead
    /// The remembered phrase of the first demonstration page, one note per ring.
    var tutorialMemoryNotes: [Int] {
        [0,4,7,12,9,5].map { mode.realizeInterval(from:tonicMIDI,intended:$0,tonic:tonicMIDI) }
    }
    var keyLabel: String { activeHarmony?.label ?? baseKeyLabel }
    /// Progress through the current chord of the harmony loop and the next
    /// chord's label, or nil when nothing is scheduled to change.
    struct Karaoke: Equatable { var fraction: Double; var current: Int; var next: Int; var currentLabel: String; var nextLabel: String }
    var harmonyKaraoke: Karaoke? {
        let duration = harmonyTimelineDuration
        guard harmonyOccupied, harmonyEvents.count >= 2, duration > 0 else { return nil }
        let events = harmonyEvents.sorted { $0.time < $1.time }
        let t = harmonyPosition*duration
        let current = events.lastIndex { $0.time <= t } ?? events.count-1
        let next = (current+1)%events.count
        let span = (events[next].time-events[current].time+duration).truncatingRemainder(dividingBy:duration)
        let elapsed = (t-events[current].time+duration).truncatingRemainder(dividingBy:duration)
        return Karaoke(fraction:span > 0 ? min(1,elapsed/span) : 0,current:current,next:next,
                       currentLabel:events[current].chord.label,nextLabel:events[next].chord.label)
    }
    var accent: Color {
        if rejected || audioError || savingError { return .init(red:0.97,green:0.34,blue:0.27) }
        return harmonyColor(activeHarmony ?? baseAccentChord)
    }
    private var baseAccentChord: HarmonyChord {
        let triad = tonicTriad
        return .init(root: tonicMIDI, minor: triad.count == 3 && (triad[1] - triad[0] + 24) % 12 == 3)
    }
    var surfaceValue: String {
        "mode:\(phase == .play ? "play" : "tutorial");instrument:\(harmonyInstrument ? "harmony" : "lead");topic:\(stage);voices:\(fingers.count);last:\(lastNote);poly:\(polyphony);octave:\(octave);register:\(selectedRegister);upper:\(upperOctave ? 1 : 0);layers:\(occupied);armed:\(armed);recording:\(recording);root:\(tonicPitchClass);scale:\(mode.rawValue);loopTouches:\(recentPerformance.hasLoopMarks ? 1 : 0);speed:\(Int((playbackSpeed*100).rounded()));engine:\(engine.isRunning ? 1 : 0);playing:\(loopRunning ? 1 : 0);background:\(backgrounded ? 1 : 0);position0:\(looper?.positionFrames(track:0) ?? 0);memory:\(ruleMemories.count);rule:\(ruleDecisions.last?.rule.rawValue ?? "none");ruleState:\(fingering.state(at:now).rawValue);phrase:\(fingering.phraseNumber);preset:\(currentPreset ?? 0);"
    }
    var cueLabel: String {
        ["Touch anywhere to play. Each touch leaves a ring where its note sounded; up to ten different notes stay visible, and they fade out about ten seconds after you lift your fingers. Tap a ring to play its note again. New places are read relative to the last touch: up or down for scale steps, sideways for semitones.",
         "The top row holds three registers, bass, tenor and alto, and the harmony tab. Tap the selected register again to raise it by an octave. Tap the waveform to edit a sound. Tap Save and a number to store it. Swipe the waveform left or right to switch sounds while playing.",
         "Each finger plays its own note. Touch with several fingers for an interval or chord.",
         "The four rings at the bottom are loops. Tap a ring to arm it; your next note starts recording. Tap again to close the loop. Swipe sideways to mute or unmute, drag up or down for volume, double-tap to delete. The button between the rings plays or pauses all loops.",
         "The harmony tab at the top right opens the chord circle. Tap a chord to play it. Its ring records chord changes the same way: tap to arm, choose chords, tap to close. The chain symbol in settings lets new melody notes follow the current chord."][stage]
    }
    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--reset-calibration") {
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("v4.advanced.") || key.hasPrefix("v4.presets.") {
                UserDefaults.standard.removeObject(forKey:key)
            }
            UserDefaults.standard.removeObject(forKey:"v4.memory.ten-note-default")
            UserDefaults.standard.removeObject(forKey:Self.followHarmonyKey)
            UserDefaults.standard.removeObject(forKey:Self.rulesKey)
            UserDefaults.standard.removeObject(forKey:Self.settingsKey)
            UserDefaults.standard.removeObject(forKey:Self.playbackSpeedKey)
            UserDefaults.standard.removeObject(forKey:Self.synthKey)
            UserDefaults.standard.removeObject(forKey:Self.harmonyKey)
            for key in [Self.motionKey,Self.harmonyPadKey,Self.harmonyArpKey,"strangemusic.harmony.arp.v3"] { UserDefaults.standard.removeObject(forKey:key) }
        }
        #endif
        let defaults = UserDefaults.standard
        leadMemories = RegisterSounds().slots(1)
        harmonyMemories = SoundMemories("v4.presets.harmony")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--reset-calibration") {
            try? FileManager.default.removeItem(at:leadBank.url)
        }
        #endif
        followHarmony = defaults.bool(forKey:Self.followHarmonyKey)
        harmonyOutput.followMelody.store(followHarmony,ordering:.releasing)
        let storedSpeed = defaults.double(forKey:Self.playbackSpeedKey)
        playbackSpeedOffset = storedSpeed.isFinite ? min(1,max(-1,storedSpeed)) : 0
        applyPlaybackSpeed()
        if let data = defaults.data(forKey:Self.harmonyKey) {
            savedHarmony = try? JSONDecoder().decode(HarmonyLoopSnapshot.self,from:data)
        }
        if defaults.object(forKey:"strangemusic.harmony.gain.v3") != nil {
            harmonyGain = min(1,max(0,defaults.double(forKey:"strangemusic.harmony.gain.v3")))
            harmonyOutput.volume.store(Float(harmonyGain),ordering:.releasing)
        }
        harmonyArpeggio = defaults.bool(forKey:"strangemusic.harmony.arp.v3")
        harmonyOutput.style.store(harmonyArpeggio ? 1 : 0,ordering:.releasing)
        if let data = defaults.data(forKey:Self.harmonyPadKey), let patch = try? JSONDecoder().decode(SynthPatch.self,from:data) { harmonyPadPatch = patch.sanitized }
        if let data = defaults.data(forKey:Self.harmonyArpKey), let patch = try? JSONDecoder().decode(SynthPatch.self,from:data) { harmonyArpPatch = patch.sanitized }
        if let data = defaults.data(forKey:Self.motionKey), let p = try? JSONDecoder().decode(HarmonyMotion.self,from:data) { harmonyMotion = p.sanitized }
        // Archived calibration and canvas data stay untouched; only rules persist.
        if let data = defaults.data(forKey:Self.rulesKey),
           let saved = try? JSONDecoder().decode(RuleFingering.Configuration.self,from:data) {
            fingering.configuration = saved
        }
        for bank in [leadBank] {
            if let data = try? Data(contentsOf:bank.url) {
                bank.saved = try? JSONDecoder().decode(LoopSnapshot.self,from:data)
                bank.needsRecovery = bank.saved == nil; bank.savingError = bank.needsRecovery
            }
        }
        savingError = leadBank.savingError
        if let data = UserDefaults.standard.data(forKey:Self.settingsKey),
           let s = try? JSONDecoder().decode(Settings.self,from:data) {
            tonicPitchClass = min(11,max(0,s.tonic)); mode = MusicalMode.playable.contains(s.mode) ? s.mode : .major
        }
        if let data = defaults.data(forKey:Self.synthKey), let patch = try? JSONDecoder().decode(SynthPatch.self,from:data) { synthPatch = patch.sanitized }
        // One-time correction requested for the installed four-note default.
        // Later choices in Settings.app remain intentional and are preserved.
        if !defaults.bool(forKey:"v4.memory.ten-note-default") {
            defaults.set(10,forKey:"v4.advanced.rules.memoryNoteCount")
            defaults.set(true,forKey:"v4.memory.ten-note-default")
        }
        harmonyOutput.tonic.store(tonicPitchClass,ordering:.releasing)
        loadAdvancedSettings()
        registerSounds.seed(synthPatch)
        selectedRegister = registerSounds.last
        registerSelection.select(selectedRegister, enteringFromHarmony: true)
        leadMemories = registerSounds.slots(selectedRegister)
        updateWorkspace(melody: leadBank.saved, harmony: savedHarmony)
    }
    /// Settings.app writes scalar values; import them on return without replacing saved loops.
    private func loadAdvancedSettings() {
        let rules = AdvancedSettings.read(fingering.configuration,prefix:"v4.advanced.rules").clamped
        if rules != fingering.configuration { updateRuleConfiguration(rules) }
        let lead = AdvancedSettings.read(synthPatch,prefix:"v4.advanced.lead").sanitized
        if lead != synthPatch { synthPatch = lead }
        let pad = AdvancedSettings.read(harmonyPadPatch,prefix:"v4.advanced.pad").sanitized
        if pad != harmonyPadPatch { harmonyPadPatch = pad }
        let arp = AdvancedSettings.read(harmonyArpPatch,prefix:"v4.advanced.arp").sanitized
        if arp != harmonyArpPatch { harmonyArpPatch = arp }
        let motion = AdvancedSettings.read(harmonyMotion,prefix:"v4.advanced.motion").sanitized
        if motion != harmonyMotion { harmonyMotion = motion }
        let defaults = UserDefaults.standard, gainKey = "v4.advanced.harmonyGain"
        if defaults.object(forKey:gainKey) == nil { defaults.set(harmonyGain,forKey:gainKey) }
        let gain = defaults.double(forKey:gainKey)
        if gain.isFinite, gain != harmonyGain { harmonyGain = min(1,max(0,gain)) }
    }
    func activate() {
        backgrounded = false; backgroundService?.cancel(); backgroundService = nil
        loadAdvancedSettings()
        installRemoteCommands()
        guard !lifecycle.interrupted, !performancePanelOpen else { return }
        _ = ensureAudio()
        tick()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-test-harmony-screen") {
            instrument = .harmony
            if !harmonyIsEnabled, let initial = harmonyChoices.dropFirst().first { chooseHarmony(initial) }
        }
        #endif
    }
    func selectRegister(_ index: Int) {
        guard (0...2).contains(index) else { return }
        let entering = harmonyInstrument
        if selectedRegister != index {
            registerSounds.store(synthPatch, at: selectedRegister)
            leadMemories = registerSounds.slots(index)
            synthPatch = registerSounds.activate(index)
        }
        registerSelection.select(index,enteringFromHarmony:entering)
        selectedRegister = registerSelection.index
        upperOctave = registerSelection.upperOctave
        if entering { switchInstrument(.lead) }
        updateWorkspace()
        for (slot,finger) in fingers {
            let midi = registerSelection.midi(note:finger.note,tonic:tonicMIDI)
            lastNote = midi; controls.legatoNote(midi,voice:slot)
            recentPerformance.contact(id: slot, kind: .move, note: midi, point: finger.point)
        }
        haptic.impactOccurred(intensity:0.5)
    }
    private func melodicPitch(_ note: Int) -> Int {
        registerSelection.midi(note:note,tonic:tonicMIDI)
    }
    private func configure() {
        for bank in [leadBank] {
            bank.controls.configure(timbre:350)
            bank.controls.setSynthPatch(synthPatch)
        }
        previewControls.configure(timbre:350)
        previewControls.setSynthPatch(synthPatch)
    }
    @discardableResult private func ensureAudio() -> Bool {
        guard !lifecycle.interrupted else { return false }
        do {
            if !engine.isRunning {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback,mode:.default)
                try session.setPreferredSampleRate(48000)
                try session.setPreferredIOBufferDuration(0.0053)
                try session.setActive(true)
                if source == nil || sampleRate != session.sampleRate {
                    for bank in [leadBank] {
                        if let old = bank.loop { old.suspend(); bank.saved = old.snapshot() }
                    }
                    if let harmonyLoop { savedHarmony = harmonyLoop.snapshot() }
                    if let source { engine.detach(source) }
                    sampleRate = session.sampleRate
                    let capture: PerformanceCapture
                    if let previous = performanceCapture, previous.sampleRate == sampleRate {
                        capture = previous
                    } else {
                        capture = PerformanceCapture(sampleRate: sampleRate)
                        performanceCapture = capture
                        recentPerformance.resetCaptureClock()
                    }
                    let performanceRecording = self.performanceRecording
                    let loop = LiveLooper(sampleRate:sampleRate)
                    if let saved = leadBank.saved {
                        if loop.restore(saved) {
                            let repairs = saved.melodies.map { $0.flatMap { LoopRhythm.melody($0).first } }
                            loop.publishRhythm(repairs, revisions: loop.rhythmRevisions())
                        } else { savingError = true; leadBank.needsRecovery = true }
                        leadBank.saved = nil
                    }
                    leadBank.loop = loop
                    let renderer = SynthRenderer(sampleRate:sampleRate,controls:leadBank.controls)
                    loop.attachTailSource(renderer); loop.attachMelodicSource(renderer)
                    loop.performanceCapture = capture
                    let harmony = HarmonyLoop(sampleRate:sampleRate,initialChord:HarmonyChord(root:tonicMIDI,minor:mode == .minor || mode == .minorPentatonic))
                    if let savedHarmony { _ = harmony.restore(savedHarmony); self.savedHarmony = nil }
                    harmonyLoop = harmony
                    harmony.setCaptureRate(playbackSpeed,atTime:now)
                    let pad = HarmonySynth(sampleRate:sampleRate)
                    harmonySynth = pad
                    let audition = HarmonySynth(sampleRate:sampleRate); harmonyPreview = audition
                    audition.setPatch(harmonyPadPatch.sanitized,style:.pad); audition.setPatch(harmonyArpPatch.sanitized,style:.arpeggio)
                    pad.setMotion(harmonyMotion); audition.setMotion(harmonyMotion)
                    pad.setPatch(harmonyPadPatch.sanitized,style:.pad); pad.setPatch(harmonyArpPatch.sanitized,style:.arpeggio)
                    let mixProcessor = AutomaticMixProcessor(sampleRate:sampleRate)
                    let alignment = PlaybackEventAlignment(sampleRate:sampleRate)
                    let outputControls = harmonyOutput
                    let speedControl = playbackRateControl
                    let preview = SynthRenderer(sampleRate:sampleRate,controls:previewControls)
                    guard let format = AVAudioFormat(standardFormatWithSampleRate:sampleRate,channels:2) else { return false }
                    var padGain: Float = 0.65, auditionMix: Float = 0
                    let node = AVAudioSourceNode(format:format) { _,timestamp,frameCount,list in
                        let hostTime = AVAudioTime.seconds(forHostTime:timestamp.pointee.mHostTime)
                        let speed = speedControl.rate.load(ordering:.acquiring)
                        harmony.prepareBuffer(atTime:hostTime,playbackRate:speed)
                        renderer.prepareBuffer(); preview.prepareBuffer()
                        pad.prepareBuffer(atTime:hostTime,playbackRate:speed); audition.prepareBuffer(atTime:hostTime,playbackRate:speed)
                        let harmonic = outputControls.enabled.load(ordering:.acquiring)
                        let tonic = outputControls.tonic.load(ordering:.acquiring)
                        let follow = outputControls.followMelody.load(ordering:.acquiring)
                        let audible = outputControls.sounding.load(ordering:.acquiring)
                        let sound: HarmonySound = outputControls.style.load(ordering:.acquiring) == 0 ? .pad : .arpeggio
                        let padVolume = outputControls.volume.load(ordering:.acquiring)
                        let auditionWord = outputControls.preview.load(ordering:.acquiring)
                        let auditionOn = auditionWord & 256 != 0
                        audition.setChord(HarmonyChord(word:auditionWord),audible:auditionOn,style:sound)
                        let capturing = performanceRecording.enabled.load(ordering: .acquiring)
                        if performanceRecording.discontinuity.exchange(false, ordering: .acquiringAndReleasing) {
                            capture.beginBuffer(frameCount: 0, capturing: false)
                        }
                        capture.beginBuffer(frameCount: Int(frameCount), capturing: capturing)
                        loop.prepareBuffer(atTime:hostTime,liveContactRevision:renderer.liveContactRevision,playbackRate:speed)
                        let buffers = UnsafeMutableAudioBufferListPointer(list)
                        for frame in 0..<Int(frameCount) {
                            alignment.process(lead:loop,harmony:harmony)
                            let chord = harmony.sample()
                            // Apply the same optional mapping to new live and recorded attacks.
                            // Held notes retain their own latched pitch; capture remains pre-harmony.
                            let melodyHarmony = harmonic && follow ? chord : nil
                            renderer.setHarmony(melodyHarmony,tonic:tonic)
                            loop.playbackHarmony = melodyHarmony
                            loop.playbackTonic = tonic
                            let harmonySounds = harmonic && audible && harmony.audible
                            if frame == 0 {
                                for voice in 0..<3 {
                                    let word = renderer.melodicFrame.word(voice)
                                    let point = word & 128 != 0 ? renderer.melodicFrame.touch(voice) : nil
                                    capture.updateTouch(id: voice, note: renderer.latchedNote(voice: voice),
                                                        point: point, attackRevision: word >> 16)
                                }
                            }
                            capture.recordChord(harmonySounds ? chord : nil)
                            pad.setChord(chord,audible:harmonySounds,style:sound)
                            let padLeft = pad.arpeggioAttackDue
                                ? pad.sample(arpeggioChord: harmony.upcomingArpeggioChord())
                                : pad.sample()
                            padGain += (padVolume-padGain)*0.002
                            let left = renderer.sample()
                            let mixed = loop.process(left:left,right:renderer.rightSample)
                            let previewLeft = preview.sample()
                            let auditionLeft = audition.sample()
                            auditionMix += ((auditionOn ? 1 : 0)-auditionMix)*0.008
                            let livePadGain = padGain*(1-auditionMix)
                            let output = mixProcessor.process(melodyLeft:mixed.0+previewLeft,melodyRight:mixed.1+preview.rightSample,harmonyLeft:padLeft*livePadGain+auditionLeft*padVolume,harmonyRight:pad.rightSample*livePadGain+audition.rightSample*padVolume)
                            capture.recordSample(left: output.0, right: output.1)
                            for (channel,buffer) in buffers.enumerated() {
                                buffer.mData?.assumingMemoryBound(to:Float.self)[frame] = channel == 0 ? output.0 : output.1
                            }
                        }
                        capture.endBuffer()
                        return noErr
                    }
                    source = node; engine.attach(node); engine.connect(node,to:engine.mainMixerNode,format:format)
                }
                configure(); engine.prepare(); try engine.start()
            }
            leadBank.controls.setPlaying(true); previewControls.setPlaying(true); audioError = false
            UIApplication.shared.isIdleTimerDisabled = !backgrounded; return true
        } catch { audioError = true; leadBank.controls.setPlaying(false); previewControls.setPlaying(false); engine.stop(); return false }
    }
    func tick() {
        ruleClock = now
        guard let loop = looper else { return }
        if let harmonyLoop {
            if harmonyCapturing && !harmonyLoop.armed && !harmonyLoop.recording {
                harmonyCapturing = false
                saveHarmony()
            }
            harmonyArmed = harmonyLoop.armed; harmonyRecording = harmonyLoop.recording
            harmonyOccupied = harmonyLoop.occupied; harmonyPlaying = harmonyLoop.playing; harmonyMuted = harmonyLoop.muted
            let presentation = harmonyLoop.presentation(atTime:now)
            harmonyPosition = presentation.position
            harmonyEvents = presentation.events
            harmonyTimelineDuration = presentation.timelineDuration
            harmonyNextEventIndex = presentation.nextEventIndex
            if harmonyOutput.enabled.load(ordering:.acquiring) {
                let next = harmonyLoop.currentChord
                if activeHarmony != next { activeHarmony = next }
            }
        }
        melodyRunning = loop.running
        loopRunning = leadBank.loop?.running == true || harmonyPlaying
        anyLoops = (leadBank.loop?.occupiedMask ?? 0) != 0 || harmonyOccupied
        occupied = loop.occupiedMask; muted = loop.mutedMask; recording = loop.recordingTrack; armed = loop.armedTrack
        for i in 0..<4 {
            if manipulations[i] == nil { gains[i] = Double(loop.gain(track:i)) }
            let length = loop.lengthFrames(track:i)
            durations[i] = Double(length)/sampleRate
            positions[i] = length > 0 ? Double(loop.positionFrames(track:i))/Double(length) : 0
            waveforms[i] = length > 0 ? loop.waveform(track:i) : nil
        }
        if recording >= 0, let waveform = loop.liveWaveform() { liveWaveform = waveform }
        if let performanceCapture {
            recentPerformance.sample(performanceCapture, loopsRunning: melodyRunning, scene: performanceScene)
        }
        for bank in [leadBank] {
            guard let storedLoop = bank.loop else { continue }
            if storedLoop.failureRevision != bank.lastFailure {
                bank.lastFailure = storedLoop.failureRevision; rejected = true; notification.notificationOccurred(.warning)
            }
            if storedLoop.snapshotAvailable {
                if !bank.snapshotDelivered {
                    bank.snapshotDelivered = true
                    let snapshot = storedLoop.snapshot()
                    let rhythmRevisions = storedLoop.rhythmRevisions()
                    storedLoop.finishSnapshot()
                    updateWorkspace(melody: snapshot)
                    writeSnapshot(snapshot,bank:bank,rhythmRevisions:rhythmRevisions)
                }
                continue
            }
            bank.snapshotDelivered = false
            if storedLoop.revision != bank.savedRevision && storedLoop.recordingTrack < 0 {
                bank.savedRevision = storedLoop.revision; storedLoop.requestSnapshot()
            }
            if bank.savingError && now >= bank.retrySaveAt { bank.retrySaveAt = now+10; storedLoop.requestSnapshot() }
        }
        savingError = leadBank.savingError
        performanceLibrary.setWorkspaceSavingError(savingError)
        updateNowPlaying()
    }
    func selectSlot(_ slot: Int) { selectedTrack = slot }
    func tapInstrumentSlot(_ slot:Int) { slotTap(slot) }
    /// One tap arms the ring; arming alone starts no period and captures no
    /// silence. The first new live note actually heard by the renderer starts
    /// recording at that audio frame. A second tap closes the loop, or — if no
    /// note was ever heard — cancels arming and leaves the old loop untouched.
    /// Arm or close is decided from the state the audio thread has published, so
    /// a second tap arriving inside one buffer period (~5 ms) of the first would
    /// read as another arm. A finger cannot do that; mirror the intent locally
    /// if a machine ever drives this faster than a hand can.
    func slotTap(_ slot: Int) {
        guard phase == .play, (0..<4).contains(slot), ensureAudio(), let loop = looper else { return }
        stopPreview(); rejected = false; selectedTrack = slot
        if loop.recordingTrack == slot {
            loop.endCapture(track:slot,commit:true,atTime:now); haptic.impactOccurred(intensity:0.6)
            #if DEBUG
            testContactTask?.cancel()
            #endif
            return
        }
        if loop.armedTrack == slot {
            loop.endCapture(track:slot,commit:false,atTime:now); haptic.impactOccurred(intensity:0.3)
            #if DEBUG
            testContactTask?.cancel()
            #endif
            return
        }
        // One ring captures at a time; close whatever another ring was doing.
        if loop.recordingTrack >= 0 { loop.endCapture(track:loop.recordingTrack,commit:true,atTime:now) }
        else if loop.armedTrack >= 0 { loop.endCapture(track:loop.armedTrack,commit:false,atTime:now) }
        liveWaveform = nil
        loop.armCapture(track:slot,atTime:now,afterContact:controls.contactRevision)
        haptic.impactOccurred(intensity:0.45)
        #if DEBUG
        scheduleTestContact(slot:slot)
        #endif
    }
    func cancelSlotCapture() {
        guard let loop = looper else { return }
        // Cancel queued arms too: a scene transition can arrive before the
        // audio thread has published the first buffer of a new capture.
        for slot in 0..<4 { loop.endCapture(track:slot,commit:false) }
        #if DEBUG
        testContactTask?.cancel()
        #endif
    }
    #if DEBUG
    // Native XCTest cannot hold one arbitrary thumb while tapping a second path.
    // This opt-in fixture sends a real model note through production DSP during
    // the native hold. It is absent from Release and never synthesizes loop PCM.
    private func scheduleTestContact(slot: Int) {
        guard ProcessInfo.processInfo.arguments.contains("--ui-test-play-during-hold") else { return }
        testContactTask?.cancel()
        testContactTask = Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(350))
            guard !Task.isCancelled, let self, self.looper?.armedTrack == slot || self.looper?.recordingTrack == slot,
                  self.fingers[2] == nil else { return }
            let visible = ProcessInfo.processInfo.arguments.contains("--ui-test-visible-loop-touches")
            let point = visible ? SurfacePoint(slot == 0 ? 0.32 : 0.65, 0.44) : SurfacePoint(0.25, 0.94)
            self.begin(slot:2,point:point)
            try? await Task.sleep(for:.milliseconds(visible ? 400 : 120))
            self.end(slot:2,point:point,cancelled:Task.isCancelled)
        }
    }
    #endif
    func slotValue(_ slot: Int) -> String {
        if armed == slot { return "Armed; play a new note" }
        if recording == slot { return "Recording; tap to close the loop" }
        guard occupied & (1 << slot) != 0 else { return "Empty; tap and play a new note" }
        return String(format:"%.2f seconds; %@; gain:%.2f",durations[slot],muted & (1 << slot) != 0 ? "muted" : "recorded",gains[slot])
    }
    func toggleTransport() {
        guard phase == .play else { return }
        if !playingParts.isEmpty { pauseTransport() }
        else { resumeTransport([.melody,.harmony]) }
    }
    private var playingParts: BackgroundAudioPolicy.Parts {
        var result: BackgroundAudioPolicy.Parts = []
        if leadBank.loop?.running == true { result.insert(.melody) }
        if harmonyLoop?.playing == true { result.insert(.harmony) }
        return result
    }
    private var hasRecordedLoops: Bool {
        (leadBank.loop?.occupiedMask ?? 0) != 0 || (leadBank.loop?.pendingPlaybackTrack ?? -1) >= 0 || harmonyLoop?.occupied == true
    }
    private var hasAudibleBackgroundLoop: Bool {
        let loop = leadBank.loop
        let pending = loop?.pendingPlaybackTrack ?? -1
        let presentMask = (loop?.occupiedMask ?? 0) | (pending >= 0 ? 1 << pending : 0)
        let audibleMask = presentMask & ~(loop?.mutedMask ?? 0)
        let audibleMelody = (0..<4).contains { audibleMask & (1 << $0) != 0 && (loop?.gain(track:$0) ?? 0) > 0.001 }
        let audibleHarmony = harmonyLoop?.occupied == true && harmonyLoop?.muted == false && harmonyGain > 0.001
            && harmonyOutput.enabled.load(ordering:.acquiring) && harmonyOutput.sounding.load(ordering:.acquiring)
        return BackgroundAudioPolicy.shouldContinue(melodicRunning:loop?.running == true,audibleMelody:audibleMelody,
                                                     harmonyRunning:harmonyLoop?.playing == true,audibleHarmony:audibleHarmony)
    }
    private func resumeTransport(_ parts: BackgroundAudioPolicy.Parts) {
        guard phase == .play, !parts.isEmpty, !lifecycle.interrupted, !performancePanelOpen,
              ensureAudio(), hasRecordedLoops else { return }
        lifecycle.cancelResume()
        enablePerformanceCapture()
        if parts.contains(.melody) { leadBank.loop?.start() }
        if parts.contains(.harmony), harmonyLoop?.occupied == true {
            harmonyLoop?.setPlaying(true)
            harmonyOutput.enabled.store(true,ordering:.releasing)
            harmonyOutput.sounding.store(true,ordering:.releasing)
            activeHarmony = harmonyLoop?.currentChord
        }
        if backgrounded { startBackgroundService() }
        // The melodic start is applied by the next audio buffer; tick publishes
        // actual playback once that command has reached the renderer.
        updateNowPlaying()
    }
    private func pauseTransport() {
        lifecycle.cancelResume()
        suspend()
    }
    func changeRoot(_ delta: Int) {
        tonicPitchClass = (tonicPitchClass+delta+12)%12
        harmonyLoop?.transpose(semitones:delta)
        if harmonyIsEnabled { activeHarmony = harmonyLoop?.currentChord }
        saveHarmony(); changedHarmony()
    }
    func changeMode(_ delta: Int) {
        let all = MusicalMode.playable, index = all.firstIndex(of:mode) ?? 0
        mode = all[(index+delta+all.count)%all.count]
        let circle = HarmonyCircle(tonic:tonicMIDI,mode:mode)
        harmonyLoop?.reconcile(with:circle)
        if let previous = activeHarmony { activeHarmony = circle.reconciled(previous) }
        saveHarmony(); changedHarmony()
    }
    private func changedHarmony() {
        releaseAll()
        configure(); persistSettings(); previewSound()
    }
    func previewSound() {
        guard ensureAudio() else { return }
        let notes = mode.previewNotes(tonic:tonicMIDI)
        playPreview(notes:notes,ending:tonicTriad,fast:true)
    }
    func beginSynthAudition() {
        guard ensureAudio() else { return }
        stopPreview(); cueActive = true
        if harmonyInstrument {
            let chord = activeHarmony ?? harmonyChoices.first(where:{$0.rootPitchClass == tonicPitchClass}) ?? HarmonyChord(root:tonicMIDI,minor:false)
            harmonyOutput.preview.store(chord.word | 256,ordering:.releasing)
        } else {
            previewControls.noteOn(melodicPitch(tonicMIDI),velocity:0.64)
        }
    }
    func previewFactorySound() {
        beginSynthAudition()
        cueTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.stopPreview()
        }
    }
    func endSynthAudition() { stopPreview() }
    func stopPreview() { harmonyOutput.preview.store(0,ordering:.releasing); cueTask?.cancel(); previewControls.allNotesOff(); cueActive = false }
    private func playPreview(notes: [Int], ending: [Int] = [], fast: Bool = false) {
        stopPreview(); cueActive = true
        cueTask = Task { [weak self] in
            guard let self else { return }
            for note in notes {
                guard !Task.isCancelled else { return }
                self.previewControls.noteOn(self.melodicPitch(note),velocity:0.52)
                try? await Task.sleep(for:.milliseconds(fast ? 95 : 300))
                guard !Task.isCancelled else { return }; self.previewControls.noteOff()
                try? await Task.sleep(for:.milliseconds(fast ? 25 : 120))
            }
            guard !Task.isCancelled else { return }
            for (i,note) in ending.enumerated() { self.previewControls.noteOn(self.melodicPitch(note),velocity:0.5,voice:i) }
            if !ending.isEmpty { try? await Task.sleep(for:.milliseconds(550)) }
            guard !Task.isCancelled else { return }
            self.previewControls.allNotesOff(); self.cueActive = false
        }
    }
    func startTutorial() {
        performanceRecording.enabled.store(false, ordering: .releasing)
        cancelSlotCapture(); cancelHarmonyCapture(); releaseAll(); leadBank.loop?.stop(); stopPreview()
        harmonyLoop?.setPlaying(false); harmonyOutput.sounding.store(false,ordering:.releasing)
        instrumentBeforeTutorial = instrument
        switchInstrument(.lead)
        stage = 0; phase = .tutorial; playTutorial()
    }
    func closeTutorial() {
        stopPreview(); releaseAll(); phase = .play
        switchInstrument(instrumentBeforeTutorial)
    }
    func tutorialPage(_ delta: Int) { stage = (stage+delta+stageCount)%stageCount; releaseAll(); playTutorial() }
    func playTutorial() {
        guard phase == .tutorial, ensureAudio() else { return }
        stopPreview(); tutorialBeat = 0; cueActive = true
        cueTask = Task { [weak self] in
            guard let self else { return }
            var step = 0
            while !Task.isCancelled {
                self.tutorialBeat = step; self.previewControls.allNotesOff()
                self.harmonyOutput.preview.store(0,ordering:.releasing)
                let beat = step%InstrumentTutorial.cycles[min(self.stage,InstrumentTutorial.cycles.count-1)]
                switch self.stage {
                case 0:
                    // The phrase, a rest, one ring tapped again, then the fade.
                    let notes = self.tutorialMemoryNotes
                    let index: Int? = beat < notes.count ? beat : (beat == 7 ? 2 : nil)
                    if let index {
                        self.previewControls.noteOn(self.melodicPitch(notes[index]),velocity:0.55)
                    }
                case 1:
                    let register = [0,1,0,1,0,0][beat]
                    self.previewControls.noteOn(RegisterPitch(note:self.tonicMIDI,octave:register,tonic:self.tonicMIDI).midi,velocity:0.55)
                case 2:
                    let function: BluesChord = [.tonic,.subdominant,.dominant,.tonic][beat]
                    let notes = RegisterPitch.foldedChord(self.mode.chordNotes(tonic:self.tonicMIDI,function:function,voices:3),tonic:self.tonicMIDI)
                    for (voice,note) in notes.enumerated() { self.previewControls.noteOn(self.melodicPitch(note),velocity:0.48,voice:voice) }
                case 3:
                    // Recording, then the closed loop repeating while it is audible.
                    if [1,2,4,5].contains(beat) {
                        let note = self.mode.realizeInterval(from:self.tonicMIDI,intended:beat%2 == 0 ? 7 : 0,tonic:self.tonicMIDI)
                        self.previewControls.noteOn(self.melodicPitch(note),velocity:beat == 5 ? 0.3 : 0.55)
                    }
                default:
                    let chords = self.harmonyChoices
                    if let index = [nil,3,nil,0,1,2,0,0][beat], chords.indices.contains(index) {
                        self.harmonyOutput.preview.store(chords[index].word | 256,ordering:.releasing)
                    }
                    if beat == 7 {
                        // Follow harmony: a melody note bends to the current chord.
                        let chord = chords.first ?? HarmonyChord(root:self.tonicMIDI,minor:false)
                        self.previewControls.noteOn(self.melodicPitch(chord.map(midi:self.tonicMIDI+5)),velocity:0.5)
                    }
                }
                try? await Task.sleep(for:.milliseconds(650))
                guard !Task.isCancelled else { return }
                self.previewControls.allNotesOff()
                if self.stage != 4 { self.harmonyOutput.preview.store(0,ordering:.releasing) }
                try? await Task.sleep(for:.milliseconds(140)); step += 1
            }
        }
    }
    func toggleSlotMute(_ slot: Int) {
        guard (0..<4).contains(slot), let loop = looper, loop.occupiedMask & (1 << slot) != 0 else { return }
        selectedTrack = slot
        // The swipe changes this bank only; paused transport remains paused.
        loop.setMuted(track:slot,muted:loop.mutedMask & (1 << slot) == 0)
        haptic.impactOccurred(intensity:0.5)
    }
    func deleteSlot(_ slot: Int) {
        guard (0..<4).contains(slot), occupied & (1 << slot) != 0 else { return }
        looper?.delete(track:slot); selectedTrack = slot; notification.notificationOccurred(.success)
    }
    /// The first tap has already provisionally armed or started this ring. The
    /// second tap cancels that provisional take before deleting exactly this bank.
    func doubleTapSlot(_ slot:Int) {
        guard (0..<4).contains(slot), let loop = looper else { return }
        if loop.armedTrack == slot || loop.recordingTrack == slot { loop.endCapture(track:slot,commit:false,atTime:now) }
        #if DEBUG
        testContactTask?.cancel()
        #endif
        guard loop.occupiedMask & (1 << slot) != 0 else { return }
        loop.delete(track:slot); selectedTrack = slot; notification.notificationOccurred(.success)
    }
    func begin(slot: Int, point: SurfacePoint) {
        guard point.valid, fingers[slot] == nil, ensureAudio() else { return }
        let time = now, position = physicalPoint(point)
        guard let decision = fingering.begin(slot:slot,at:position,time:time,tonic:tonicMIDI,mode:mode,surface:surfaceSize) else { return }
        stopPreview(); controls.noteOff(voice:slot); rejected = false
        if fingers.isEmpty { polyphony = 0 }
        enablePerformanceCapture()
        fingers[slot] = Finger(note:decision.note,point:point)
        recentPerformance.contact(id: slot, kind: .attack, note: melodicPitch(decision.note), point: point)
        polyphony = max(polyphony,fingers.count)
        controls.expression(PerformanceDynamics.liveExpression,voice:slot)
        sound(decision.note,slot:slot,newContact:true)
        rememberDecision(decision)
        ruleClock = time
    }
    private func sound(_ note: Int, slot: Int, velocity: Double = PerformanceDynamics.liveVelocity, newContact: Bool = false) {
        let midi = melodicPitch(note)
        lastNote = midi; controls.bend(0,voice:slot); controls.noteOn(midi,velocity:velocity,voice:slot,newContact:newContact,point:fingers[slot]?.point)
    }
    func move(slot: Int, point: SurfacePoint) {
        guard point.valid, var finger = fingers[slot] else { return }
        let time = now, position = physicalPoint(point)
        let decision = fingering.move(slot:slot,at:position,time:time,tonic:tonicMIDI,mode:mode)
        if let decision {
            finger.note = decision.note
            let midi = melodicPitch(finger.note)
            lastNote = midi; controls.legatoNote(midi,voice:slot)
            rememberDecision(decision)
        }
        finger.point = point; fingers[slot] = finger
        recentPerformance.contact(id: slot, kind: .move, note: melodicPitch(finger.note), point: point)
        controls.bend(0,voice:slot)
        controls.touchPosition(point,voice:slot)
        controls.expression(PerformanceDynamics.liveExpression,voice:slot)
        ruleClock = time
    }
    func end(slot: Int, point: SurfacePoint, cancelled: Bool) {
        guard let finger = fingers[slot] else { return }
        let time = now
        controls.noteOff(voice:slot)
        recentPerformance.contact(id: slot, kind: .release, note: melodicPitch(finger.note),
                                  point: point.valid ? point : finger.point)
        fingering.end(slot:slot,at:physicalPoint(point),time:time,cancelled:cancelled)
        fingers.removeValue(forKey:slot)
        ruleClock = time
    }

    func releaseAll(clearFingering: Bool = true) {
        leadBank.controls.allNotesOff()
        for (slot, finger) in fingers {
            recentPerformance.contact(id: slot, kind: .release, note: melodicPitch(finger.note), point: finger.point)
        }
        fingers.removeAll()
        if clearFingering {
            fingering.reset()
        } else {
            let time = now
            for slot in fingering.active.keys.sorted() { fingering.end(slot:slot,time:time,cancelled:true) }
        }
        ruleClock = now
    }
    func openingSettings() {
        performanceRecording.enabled.store(false, ordering: .releasing)
        cancelSlotCapture(); cancelHarmonyCapture(); releaseAll(clearFingering:false); stopPreview()
    }
    func closingSettings() {
        persistSession()
        // Retain the last captured segment until performance actually resumes.
        if loopRunning || harmonyOutput.sounding.load(ordering: .acquiring) { enablePerformanceCapture() }
    }
    func setLoopGain(_ slot:Int,_ gain:Double) {
        guard (0..<4).contains(slot) else { return }
        gains[slot] = min(1,max(0,gain)); looper?.setGain(track:slot,gain:Float(gains[slot]))
    }
    func updateManipulation(_ slot:Int,_ value:LoopSlotGesture.Feedback?) { manipulations[slot] = value }
    func switchInstrument(_ next:Instrument) {
        guard instrument != next else { return }
        // Navigation leaves both loop timelines and recording intent untouched.
        releaseAll(); stopPreview()
        instrument = next
        selectedTrack = currentBank.selectedTrack
        waveforms = [nil,nil,nil,nil]; liveWaveform = nil
        manipulations = [nil,nil,nil,nil]
        tick()
    }
    func chooseHarmony(_ chord:HarmonyChord) {
        guard ensureAudio() else { return }
        enablePerformanceCapture()
        harmonyOutput.enabled.store(true,ordering:.releasing); harmonyOutput.sounding.store(true,ordering:.releasing)
        harmonyLoop?.setMuted(false); harmonyLoop?.select(chord,atTime:now)
        activeHarmony = chord; haptic.impactOccurred(intensity:0.45)
        if !harmonyCapturing { saveHarmony() }
    }
    /// The harmonic ring follows the same tap contract as the melodic rings: a
    /// tap arms it, the first chosen chord starts its period, a tap closes it.
    func harmonyTap() {
        guard ensureAudio(), let harmonyLoop else { return }
        if harmonyLoop.recording {
            harmonyLoop.release(atTime:now,commit:true,groove:harmonySynth?.grooveSnapshot); harmonyCapturing = false
            haptic.impactOccurred(intensity:0.6)
        } else if harmonyLoop.armed {
            harmonyLoop.release(atTime:now,commit:false); harmonyCapturing = false
            haptic.impactOccurred(intensity:0.3)
        } else {
            harmonyCapturing = true; harmonyLoop.arm(atTime:now); haptic.impactOccurred(intensity:0.45)
            #if DEBUG
            let fastHarmony = ProcessInfo.processInfo.arguments.contains("--ui-test-fast-harmony")
            let heldHarmony = ProcessInfo.processInfo.arguments.contains("--ui-test-held-harmony")
            if fastHarmony || heldHarmony || ProcessInfo.processInfo.arguments.contains("--ui-test-play-during-hold") {
                testHarmonyTask?.cancel()
                testHarmonyTask = Task { [weak self] in
                    try? await Task.sleep(for:.milliseconds(350))
                    guard !Task.isCancelled, let self, self.harmonyCapturing else { return }
                    let sequence = fastHarmony ? [1,0,2,0,2,2,2] : heldHarmony ? [0,0,0,0] : [1,0]
                    for (step,index) in sequence.enumerated() {
                        if step > 0 { try? await Task.sleep(for:.milliseconds(fastHarmony ? 80 : heldHarmony ? 100 : 250)) }
                        guard !Task.isCancelled, self.harmonyCapturing else { return }
                        self.chooseHarmony(self.harmonyChoices[index])
                    }
                }
            }
            #endif
            return
        }
        saveHarmony()
        #if DEBUG
        testHarmonyTask?.cancel()
        #endif
    }
    func cancelHarmonyCapture() {
        if harmonyCapturing { harmonyLoop?.release(atTime:now,commit:false) }
        harmonyCapturing = false
        #if DEBUG
        testHarmonyTask?.cancel()
        #endif
    }
    func muteHarmony() { harmonyLoop?.setMuted(!(harmonyLoop?.muted ?? false)); saveHarmony() }
    func deleteHarmony() { harmonyLoop?.clear(); harmonyOutput.sounding.store(false,ordering:.releasing); saveHarmony() }
    func doubleTapHarmony() {
        if harmonyCapturing { harmonyLoop?.release(atTime:now,commit:false); harmonyCapturing = false }
        #if DEBUG
        testHarmonyTask?.cancel()
        #endif
        guard harmonyLoop?.occupied == true else { saveHarmony(); return }
        deleteHarmony(); notification.notificationOccurred(.success)
    }
    func disableHarmony() {
        cancelHarmonyCapture(); harmonyLoop?.setPlaying(false)
        harmonyOutput.enabled.store(false,ordering:.releasing); harmonyOutput.sounding.store(false,ordering:.releasing); activeHarmony = nil
    }
    private func applyHarmonyPatch(_ style: HarmonySound) {
        let patch = (style == .pad ? harmonyPadPatch : harmonyArpPatch).sanitized
        AdvancedSettings.write(patch,prefix:style == .pad ? "v4.advanced.pad" : "v4.advanced.arp")
        harmonySynth?.setPatch(patch,style:style)
        harmonyPreview?.setPatch(patch,style:style)
        if let data = try? JSONEncoder().encode(patch) {
            UserDefaults.standard.set(data,forKey:style == .pad ? Self.harmonyPadKey : Self.harmonyArpKey)
        }
    }
    private func saveHarmony() {
        guard let harmonyLoop else { return }
        let snapshot = harmonyLoop.snapshot()
        if let data = try? JSONEncoder().encode(snapshot) { UserDefaults.standard.set(data,forKey:Self.harmonyKey) }
        updateWorkspace(harmony: snapshot)
    }
    private func persistSettings() {
        if let data = try? JSONEncoder().encode(Settings(tonic:tonicPitchClass,mode:mode)) {
            UserDefaults.standard.set(data,forKey:Self.settingsKey)
        }
    }
    func persistSession() {
        persistSettings(); saveHarmony(); saveRules()
        for bank in [leadBank] {
            guard let loop = bank.loop else { continue }
            if engine.isRunning { if !loop.snapshotAvailable { loop.requestSnapshot() } }
            else {
                let snapshot = loop.snapshot()
                updateWorkspace(melody: snapshot)
                writeSnapshot(snapshot,bank:bank,rhythmRevisions:loop.rhythmRevisions())
            }
        }
    }
    private func writeSnapshot(_ snapshot: LoopSnapshot,bank:InstrumentLoopStorage,rhythmRevisions:[UInt64]) {
        // Preserve failed input byte-for-byte before an empty/new session may replace it.
        if bank.needsRecovery {
            let recovery = bank.url.deletingLastPathComponent().appendingPathComponent("strange-recovery-\(UUID().uuidString).json")
            do { try FileManager.default.copyItem(at:bank.url,to:recovery); bank.needsRecovery = false }
            catch { bank.savingError = true; savingError = true; bank.retrySaveAt = now+10; return }
        }
        let url = bank.url, previous = bank.saveTask, loop = bank.loop
        let background = UIApplication.shared.beginBackgroundTask(withName:"Save music")
        bank.saveTask = Task { [weak self] in
            await previous?.value
            let repairs = await Task.detached(priority:.utility) {
                snapshot.melodies.map { $0.flatMap { LoopRhythm.melody($0).first } }
            }.value
            loop?.publishRhythm(repairs, revisions: rhythmRevisions)
            let success = await Task.detached(priority:.utility) {
                do { let data = try JSONEncoder().encode(snapshot); try data.write(to:url,options:.atomic); return true }
                catch { return false }
            }.value
            bank.savingError = !success
            if let self {
                self.savingError = self.leadBank.savingError
                self.performanceLibrary.setWorkspaceSavingError(self.savingError)
            }
            if !success { bank.retrySaveAt = (self?.now ?? 0)+10 }
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }
    /// Scene changes release the performed gesture, never a completed loop.
    func leaveForeground(background:Bool) {
        stopPreview(); cancelSlotCapture(); cancelHarmonyCapture(); releaseAll()
        UIApplication.shared.isIdleTimerDisabled = false
        guard background else { return }
        backgrounded = true
        // A freely held pad belongs to the screen gesture. Only an actual
        // recorded harmony loop keeps its sound alive behind the lock screen.
        if harmonyLoop?.occupied != true || harmonyLoop?.playing != true {
            harmonyOutput.sounding.store(false,ordering:.releasing)
        }
        // Give already queued close/start commands one audio buffer to arrive.
        // The first background service tick stops an idle/silent engine.
        if engine.isRunning && !lifecycle.interrupted {
            persistSession(); startBackgroundService(); updateNowPlaying()
        } else { suspend() }
    }
    private func startBackgroundService() {
        backgroundService?.cancel()
        backgroundService = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
                guard let self, self.backgrounded, !Task.isCancelled else { return }
                self.tick() // Completes snapshot handoff without a visible SwiftUI timer.
                if !self.hasAudibleBackgroundLoop { self.suspend(); return }
            }
        }
    }
    func handleAudioInterruption(_ notification:Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue:raw) else { return }
        if type == .began {
            lifecycle.beginInterruption(playing:playingParts)
            suspend(deactivateSession:false)
        } else {
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let parts = lifecycle.endInterruption(shouldResume:AVAudioSession.InterruptionOptions(rawValue:rawOptions).contains(.shouldResume))
            if !parts.isEmpty { resumeTransport(parts) }
            updateNowPlaying()
        }
    }
    func handleAudioRouteChange(_ notification:Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue:raw) == .oldDeviceUnavailable else { return }
        // Unplugged headphones must never transfer a private loop to the speaker.
        pauseTransport()
    }
    private func installRemoteCommands() {
        guard remoteTargets.isEmpty else { return }
        UIApplication.shared.beginReceivingRemoteControlEvents()
        let center = MPRemoteCommandCenter.shared()
        remoteTargets.append((center.playCommand,center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resumeTransport([.melody,.harmony]) }
            return .success
        }))
        remoteTargets.append((center.pauseCommand,center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pauseTransport() }
            return .success
        }))
        remoteTargets.append((center.stopCommand,center.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pauseTransport() }
            return .success
        }))
        remoteTargets.append((center.togglePlayPauseCommand,center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggleTransport() }
            return .success
        }))
        center.nextTrackCommand.isEnabled = false; center.previousTrackCommand.isEnabled = false
        center.skipForwardCommand.isEnabled = false; center.skipBackwardCommand.isEnabled = false
        center.changePlaybackPositionCommand.isEnabled = false
        updateNowPlaying()
    }
    private func updateNowPlaying() {
        guard !remoteTargets.isEmpty else { return }
        let available = hasRecordedLoops
        let playing = engine.isRunning && !playingParts.isEmpty && !lifecycle.interrupted
        let state = (available ? 1 : 0) | (playing ? 2 : 0) | (lifecycle.interrupted ? 4 : 0)
        guard state != nowPlayingState else { return }
        nowPlayingState = state
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.isEnabled = available && !playing && !lifecycle.interrupted
        commands.pauseCommand.isEnabled = playing
        commands.stopCommand.isEnabled = available
        commands.togglePlayPauseCommand.isEnabled = available && !lifecycle.interrupted
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : available ? .paused : .stopped
        MPNowPlayingInfoCenter.default().nowPlayingInfo = available ? [
            MPMediaItemPropertyTitle:"Vibophone",
            MPMediaItemPropertyArtwork:Self.artwork,
            MPNowPlayingInfoPropertyIsLiveStream:true,
            MPNowPlayingInfoPropertyPlaybackRate:playing ? playbackSpeed : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate:1.0,
            MPNowPlayingInfoPropertyMediaType:MPNowPlayingInfoMediaType.audio.rawValue
        ] : nil
    }
    private static let artwork:MPMediaItemArtwork = {
        let image = UIImage(named:"Artwork") ?? UIImage()
        return MPMediaItemArtwork(boundsSize:image.size) { _ in image }
    }()
    func suspend(deactivateSession:Bool = true) {
        backgroundService?.cancel(); backgroundService = nil
        stopPreview(); cancelSlotCapture(); cancelHarmonyCapture(); releaseAll()
        leadBank.controls.setPlaying(false); previewControls.setPlaying(false); engine.stop()
        performanceRecording.enabled.store(false, ordering: .releasing)
        performanceRecording.discontinuity.store(true, ordering: .releasing)
        recentPerformance.clearLoopVisuals()
        harmonyLoop?.setPlaying(false); harmonyOutput.sounding.store(false,ordering:.releasing)
        leadBank.loop?.suspend(); persistSession()
        loopRunning = false; melodyRunning = false; recording = -1; armed = -1
        UIApplication.shared.isIdleTimerDisabled = false
        if deactivateSession { try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation) }
        updateNowPlaying()
    }
}

extension InstrumentModel {
    private func enablePerformanceCapture() {
        guard phase == .play, !performancePanelOpen else { return }
        performanceRecording.enabled.store(true, ordering: .releasing)
    }

    var performanceMemory: [PerformanceScene.Memory] {
        let width = max(1, surfaceSize.width)
        return ruleMemories.map {
            PerformanceScene.Memory(point: surfacePoint($0.point), note: $0.note, opacity: $0.opacity,
                                    radius: ruleConfiguration.repeatRadius / width, contactID: $0.contactID)
        }
    }

    private var performanceScene: PerformanceScene {
        let loops = (0..<4).map { index in
            let bit = 1 << index
            let isRecording = recording == index
            let peaks = (isRecording ? liveWaveform : waveforms[index])?.peaks ?? []
            let compactPeaks: [Float]
            if peaks.count > 48 {
                compactPeaks = (0..<48).map { bin in
                    let lower = bin * peaks.count / 48
                    let upper = (bin + 1) * peaks.count / 48
                    return peaks[lower..<upper].max() ?? 0
                }
            } else {
                compactPeaks = peaks
            }
            return PerformanceScene.Loop(peaks: compactPeaks,
                                         position: melodyRunning && occupied & bit != 0 ? positions[index] : nil,
                                         muted: muted & bit != 0, recording: isRecording,
                                         occupied: occupied & bit != 0)
        }
        let choices = harmonyChoices
        let orbit = PerformanceScene.Loop(position: harmonyPlaying ? harmonyPosition : nil,
                                          muted: harmonyMuted, recording: harmonyRecording,
                                          occupied: harmonyOccupied,
                                          eventStarts: harmonyTimelineDuration > 0
                                              ? harmonyEvents.map { $0.time / harmonyTimelineDuration } : [],
                                          eventChords: harmonyEvents.map(\.chord))
        let width = max(1, surfaceSize.width), height = max(1, surfaceSize.height)
        return .init(isHarmony: harmonyInstrument, chord: activeHarmony, choices: choices,
                     accent: baseAccentChord, memory: performanceMemory, loops: loops, harmonyLoop: orbit,
                     surfaceAspect: width / height, visibleHeight: min(1, (memoryDrawingHeight ?? height) / height),
                     contactRadius: ruleConfiguration.repeatRadius / width,
                     selectedRegister: selectedRegister, upperOctave: upperOctave)
    }

    func openPerformanceLibrary() {
        guard !performancePanelOpen else { return }
        performancePanelOpen = true
        let panelID = UUID()
        performancePanelID = panelID
        performanceResumeParts = playingParts
        tick()
        suspend()
        tick()
        performanceSuggestion = nil
        frozenPerformance = nil
        guard let performanceCapture else { return }
        let scenes = recentPerformance.sceneHistory(fallback: performanceScene)
        let read = Task.detached(priority: .userInitiated) {
            guard let capture = performanceCapture.snapshot(), !Task.isCancelled,
                  let selection = RecentPerformance.select(capture, scenes: scenes) else { return nil as FrozenPerformance? }
            return FrozenPerformance(capture: capture, scenes: scenes, selection: selection)
        }
        performanceRead = read
        Task { [weak self] in
            guard let result = await read.value, let self, self.performancePanelID == panelID else { return }
            self.frozenPerformance = result
            self.performanceSuggestion = result.selection.suggested.map { Double($0.count) / result.capture.sampleRate }
        }
    }

    func closePerformanceLibrary() {
        performancePanelOpen = false
        performancePanelID = nil
        performanceRead?.cancel()
        performanceRead = nil
        frozenPerformance = nil
        performanceSuggestion = nil
        let resumeParts = performanceResumeParts
        performanceResumeParts = []
        guard !backgrounded else { return }
        if resumeParts.isEmpty { _ = ensureAudio() }
        else { resumeTransport(resumeParts) }
    }

    private struct FrozenPerformance: Sendable {
        let capture: PerformanceCapture.Snapshot
        let scenes: [PerformanceSceneEvent]
        let selection: PerformanceSelection
    }

    func savePerformance(_ kind: PerformanceSaveKind) async throws -> PerformanceTake {
        let panelID = performancePanelID
        let result: FrozenPerformance?
        if let frozenPerformance { result = frozenPerformance }
        else { result = await performanceRead?.value }
        guard let result, panelID == performancePanelID else { throw PerformanceLibraryError.noRecentPlay }
        frozenPerformance = result
        let range: Range<Int64>
        switch kind {
        case .recent: range = result.selection.recent
        case .suggested:
            guard let suggested = result.selection.suggested else { throw PerformanceLibraryError.noRecentPlay }
            range = suggested
        }
        return try await performanceLibrary.save(result.capture, scenes: result.scenes, range: range)
    }

    private func updateWorkspace(melody: LoopSnapshot? = nil, harmony: HarmonyLoopSnapshot? = nil) {
        if let melody { workspaceMelody = melody }
        if let harmony { workspaceHarmony = harmony }
        let snapshot = workspaceMelody ?? LoopSnapshot(sampleRate: sampleRate, muted: 0,
                                                        layers: [Data(), Data(), Data(), Data()], positions: [0, 0, 0, 0])
        let loopPeaks = waveforms.compactMap { $0?.peaks }.max { $0.count < $1.count }
        let thumbnail = loopPeaks.map { PerformanceThumbnail(peaks: $0, chord: baseAccentChord) }
            ?? workspaceHarmony.flatMap { PerformanceLibrary.harmonyThumbnail($0, chord: baseAccentChord) }
        performanceLibrary.updateWorkspace(.init(melody: snapshot, harmony: workspaceHarmony,
                                                 tonic: tonicPitchClass, mode: mode, lead: synthPatch,
                                                 pad: harmonyPadPatch, arpeggio: harmonyArpPatch,
                                                 arpeggioEnabled: harmonyArpeggio, harmonyGain: harmonyGain,
                                                 harmonyMotion: harmonyMotion, followHarmony: followHarmony,
                                                 speedOffset: playbackSpeedOffset, register: selectedRegister,
                                                 upperOctave: upperOctave, thumbnail: thumbnail), error: savingError)
    }

    func restorePerformanceIdea(_ id: UUID) async throws {
        let idea = try await performanceLibrary.idea(id: id)
        guard performancePanelOpen, (0..<12).contains(idea.tonic), MusicalMode.playable.contains(idea.mode),
              (0...2).contains(idea.register), (0...1).contains(idea.harmonyGain), (-1...1).contains(idea.speedOffset) else {
            throw PerformanceLibraryError.restoreFailed
        }
        // The library pauses the instrument, so its existing banks can be
        // restored directly after the whole candidate has been validated.
        let validationHarmony = HarmonyLoop(sampleRate: sampleRate, initialChord: .init(root: 48 + idea.tonic, minor: idea.mode == .minor))
        guard idea.harmony.map(validationHarmony.restore) ?? true else {
            throw PerformanceLibraryError.restoreFailed
        }
        if engine.isRunning { suspend() }
        guard let looper, let harmonyLoop else { throw PerformanceLibraryError.restoreFailed }
        let restoredHarmony = idea.harmony ?? validationHarmony.snapshot()
        guard looper.restore(idea.melody), harmonyLoop.restore(restoredHarmony) else {
            throw PerformanceLibraryError.restoreFailed
        }
        performanceResumeParts = []
        tonicPitchClass = idea.tonic
        mode = idea.mode
        registerSounds.store(synthPatch, at: selectedRegister)
        _ = registerSounds.activate(idea.register)
        leadMemories = registerSounds.slots(idea.register)
        synthPatch = idea.lead.sanitized
        harmonyPadPatch = idea.pad.sanitized
        harmonyArpPatch = idea.arpeggio.sanitized
        harmonyArpeggio = idea.arpeggioEnabled
        harmonyGain = idea.harmonyGain
        harmonyMotion = idea.harmonyMotion.sanitized
        followHarmony = idea.followHarmony
        playbackSpeedOffset = idea.speedOffset
        registerSelection = .init()
        registerSelection.select(idea.register, enteringFromHarmony: true)
        if idea.upperOctave { registerSelection.select(idea.register) }
        selectedRegister = registerSelection.index
        upperOctave = registerSelection.upperOctave
        harmonyOutput.enabled.store(false, ordering: .releasing)
        activeHarmony = nil
        releaseAll()
        configure()
        persistSession()
        await leadBank.saveTask?.value
        guard !leadBank.savingError else { throw PerformanceLibraryError.restoreFailed }
        tick()
    }
}
