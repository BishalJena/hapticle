import Foundation

/// Decides when the radial menu may come back on a fidget that keeps moving
/// after the finger lifts (the Blob). The menu stays hidden while the finger
/// is down or anything is still moving, unless the screen has been held
/// still-down for `holdToRevealSeconds`, which brings it back right away.
/// A blob resting on the tiles around the menu button blocks it outright,
/// hold or not, until those tiles are clear.
struct MenuRevealGate {
    static let holdToRevealSeconds: TimeInterval = 3

    private(set) var isTouching = false
    private(set) var isFidgetMoving = false
    private(set) var isHoldRevealed = false
    private(set) var isZoneBlocked = false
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

    mutating func zoneBlockedChanged(_ blocked: Bool) {
        isZoneBlocked = blocked
    }

    /// Call while the finger is down. Returns `true` once, at the moment the
    /// current touch has been held for `holdToRevealSeconds`.
    mutating func checkHold(at time: TimeInterval) -> Bool {
        guard isTouching, !isHoldRevealed, !isZoneBlocked, let start = touchStartedAt,
              time - start >= Self.holdToRevealSeconds - 0.001 else { return false }
        isHoldRevealed = true
        return true
    }

    /// The menu may be on screen: nothing rests by the menu button, and
    /// either a hold revealed it or the finger is up and every blob has settled.
    var mayShowMenu: Bool {
        !isZoneBlocked && (isHoldRevealed || (!isTouching && !isFidgetMoving))
    }
}
