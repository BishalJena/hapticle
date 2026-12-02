import Foundation

/// Decides when the radial menu may come back on a fidget that keeps moving
/// after the finger lifts (the Blob). The menu stays hidden while the finger
/// is down or anything is still moving, unless the screen has been held
/// still-down for `holdToRevealSeconds`, which brings it back right away.
struct MenuRevealGate {
    static let holdToRevealSeconds: TimeInterval = 3

    private(set) var isTouching = false
    private(set) var isFidgetMoving = false
    private(set) var isHoldRevealed = false
    private var touchStartedAt: TimeInterval?

    /// Call on every touch move. Returns `true` when this starts a new touch.
    @discardableResult
    mutating func touchChanged(at time: TimeInterval) -> Bool {
        guard !isTouching else { return false }
        isTouching = true
        touchStartedAt = time
        isHoldRevealed = false
        return true
    }

    /// The finger lifted. A menu revealed by holding stays revealed until the
    /// next touch.
    mutating func touchEnded() {
        isTouching = false
        touchStartedAt = nil
    }

    mutating func fidgetMovingChanged(_ moving: Bool) {
        isFidgetMoving = moving
    }

    /// Call while the finger is down. Returns `true` once, at the moment the
    /// current touch has been held for `holdToRevealSeconds`.
    mutating func checkHold(at time: TimeInterval) -> Bool {
        guard isTouching, !isHoldRevealed, let start = touchStartedAt,
              time - start >= Self.holdToRevealSeconds - 0.001 else { return false }
        isHoldRevealed = true
        return true
    }

    /// The menu may be on screen: revealed by a hold, or the finger is up and
    /// every blob has settled.
    var mayShowMenu: Bool { isHoldRevealed || (!isTouching && !isFidgetMoving) }
}
