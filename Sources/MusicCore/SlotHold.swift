import Foundation

/// What one owned contact on a loop ring turned out to be.
///
/// The v2.3 hold-to-record recognizer and its vertical swipe-to-delete lived
/// here. Both are superseded: recording is armed and closed by taps, and
/// deletion is a completed double tap arbitrated after `LoopSlotGesture`.
/// The minimum performed period and the outcome vocabulary remain shared.
public enum SlotHold {
    public enum Release: Equatable { case none, select, cancel, mute }
    /// Shortest period a released take may describe, as before.
    public static let minimumDuration = 0.28
}
