import Foundation

/// Read-only instrument state at a point on the captured audio timeline.
public struct PerformanceScene: Codable, Equatable, Sendable {
    public struct Memory: Codable, Equatable, Sendable {
        public let point: SurfacePoint
        public let note: Int
        public let opacity: Double
        public let radius: Double
        public let contactID: Int?

        public init(point: SurfacePoint, note: Int, opacity: Double, radius: Double, contactID: Int? = nil) {
            self.point = point
            self.note = note
            self.opacity = opacity
            self.radius = radius
            self.contactID = contactID
        }
    }

    public struct Loop: Codable, Equatable, Sendable {
        public var peaks: [Float] = []
        public var position: Double?
        public var muted = false
        public var recording = false
        public var occupied = false
        public var eventStarts: [Double] = []
        public var eventChords: [HarmonyChord] = []

        public init(peaks: [Float] = [], position: Double? = nil, muted: Bool = false,
                    recording: Bool = false, occupied: Bool = false,
                    eventStarts: [Double] = [], eventChords: [HarmonyChord] = []) {
            self.peaks = peaks
            self.position = position
            self.muted = muted
            self.recording = recording
            self.occupied = occupied
            self.eventStarts = eventStarts
            self.eventChords = eventChords
        }
    }

    public let isHarmony: Bool
    public let chord: HarmonyChord?
    public let choices: [HarmonyChord]
    public let accent: HarmonyChord
    public let memory: [Memory]
    public let loops: [Loop]
    public let harmonyLoop: Loop
    public let surfaceAspect: Double
    public let visibleHeight: Double
    public let contactRadius: Double?
    public let selectedRegister: Int
    public let upperOctave: Bool

    public init(isHarmony: Bool, chord: HarmonyChord?, choices: [HarmonyChord], accent: HarmonyChord,
                memory: [Memory], loops: [Loop], harmonyLoop: Loop,
                surfaceAspect: Double, visibleHeight: Double = 1,
                contactRadius: Double = 28.0 / 390, selectedRegister: Int = 1, upperOctave: Bool = false) {
        self.isHarmony = isHarmony
        self.chord = chord
        self.choices = choices
        self.accent = accent
        self.memory = memory
        self.loops = loops
        self.harmonyLoop = harmonyLoop
        self.surfaceAspect = surfaceAspect
        self.visibleHeight = visibleHeight
        self.contactRadius = contactRadius
        self.selectedRegister = selectedRegister
        self.upperOctave = upperOctave
    }
}

public struct PerformanceSceneEvent: Codable, Equatable, Sendable {
    public let frame: Int64
    public let scene: PerformanceScene

    public init(frame: Int64, scene: PerformanceScene) {
        self.frame = frame
        self.scene = scene
    }
}
