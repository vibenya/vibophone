import Foundation

/// A causal input stream; decisions are observations, never inputs to replay.
public struct FingeringSession: Codable, Sendable {
    public struct Event: Codable, Sendable {
        public enum Action: String, Codable, Sendable { case begin, move, end, cancel, reset, configure }
        public var action: Action
        public var slot: Int
        public var point: SurfacePoint
        public var time: Double
        public var tonic: Int
        public var mode: MusicalMode
        public var surface: SurfaceSize?
        public var releasePoint: SurfacePoint?
        public var memoryMaxY: Double?
        public var configuration: RuleFingering.Configuration?
        public var decision: RuleFingering.Decision?
        public init(action: Action, slot: Int = 0, point: SurfacePoint = .init(0,0), time: Double,
                    tonic: Int = 60, mode: MusicalMode = .major,
                    configuration: RuleFingering.Configuration? = nil, surface: SurfaceSize? = nil, releasePoint: SurfacePoint? = nil, memoryMaxY: Double? = nil, decision: RuleFingering.Decision? = nil) {
            self.action = action; self.slot = slot; self.point = point; self.time = time
            self.tonic = tonic; self.mode = mode; self.configuration = configuration; self.surface = surface; self.releasePoint = releasePoint; self.memoryMaxY = memoryMaxY; self.decision = decision
        }
    }
    public let version: Int
    public let configuration: RuleFingering.Configuration
    public private(set) var events: [Event] = []
    public private(set) var truncated = false
    public init(configuration: RuleFingering.Configuration = .init()) {
        version = 5; self.configuration = configuration
    }
    public mutating func append(_ event: Event) {
        // Keep a replayable prefix rather than dropping its initial musical state.
        guard events.count < 20_000 else { truncated = true; return }
        events.append(event)
    }
    public enum ReplayError: Error { case unsupportedVersion, tooManyEvents }
    public func replay(configuration override: RuleFingering.Configuration? = nil) throws -> [RuleFingering.Decision?] {
        guard version == 5 else { throw ReplayError.unsupportedVersion }
        guard events.count <= 20_000 else { throw ReplayError.tooManyEvents }
        var engine = RuleFingering(configuration:override ?? configuration)
        return events.map { event in
            engine.memoryMaxY = event.memoryMaxY
            switch event.action {
            case .begin:
                return engine.begin(slot:event.slot,at:event.point,time:event.time,tonic:event.tonic,mode:event.mode,surface:event.surface ?? .init(width:390,height:650))
            case .move:
                return engine.move(slot:event.slot,at:event.point,time:event.time,tonic:event.tonic,mode:event.mode)
            case .end, .cancel:
                engine.end(slot:event.slot,at:event.releasePoint,time:event.time,cancelled:event.action == .cancel)
            case .reset: engine.reset()
            case .configure: engine.configuration = override ?? event.configuration ?? engine.configuration
            }
            return nil
        }
    }
}
