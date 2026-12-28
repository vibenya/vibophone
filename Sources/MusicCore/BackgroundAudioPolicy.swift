/// User playback intent across system interruptions. An inactive scene alone is
/// not an interruption; an audible completed loop may keep playing when locked.
public struct BackgroundAudioPolicy: Sendable {
    public struct Parts: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let melody = Parts(rawValue:1)
        public static let harmony = Parts(rawValue:2)
    }
    public private(set) var interrupted = false
    private var resumeParts: Parts = []
    public init() {}
    public static func shouldContinue(melodicRunning:Bool,audibleMelody:Bool,harmonyRunning:Bool,audibleHarmony:Bool) -> Bool {
        (melodicRunning && audibleMelody) || (harmonyRunning && audibleHarmony)
    }
    public mutating func beginInterruption(playing:Parts) {
        guard !interrupted else { return }
        interrupted = true; resumeParts = playing
    }
    public mutating func cancelResume() { resumeParts = [] }
    public mutating func endInterruption(shouldResume:Bool) -> Parts {
        let parts = interrupted && shouldResume ? resumeParts : []
        interrupted = false; resumeParts = []
        return parts
    }
}
