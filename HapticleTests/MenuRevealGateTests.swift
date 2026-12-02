import Testing
import Foundation
@testable import Hapticle

/// When the menu may come back on the Blob screen.
struct MenuRevealGateTests {

    @Test func menuWaitsForTheFingerToLiftAndBlobsToSettle() {
        var gate = MenuRevealGate()
        #expect(gate.mayShowMenu)

        gate.touchChanged(at: 0)
        gate.fidgetMovingChanged(true)
        #expect(!gate.mayShowMenu)

        gate.touchEnded()
        #expect(!gate.mayShowMenu)                  // blobs still moving

        gate.fidgetMovingChanged(false)
        #expect(gate.mayShowMenu)
    }

    @Test func holdingForThreeSecondsRevealsTheMenu() {
        var gate = MenuRevealGate()
        let began = gate.touchChanged(at: 10)
        #expect(began)
        gate.fidgetMovingChanged(true)

        let beganAgain = gate.touchChanged(at: 11)
        #expect(!beganAgain)                        // same touch, not a new one
        let early = gate.checkHold(at: 12.5)
        #expect(!early)
        let held = gate.checkHold(at: 13)
        #expect(held)
        #expect(gate.mayShowMenu)                   // even though blobs are moving
        let again = gate.checkHold(at: 14)
        #expect(!again)                             // fires only once
    }

    @Test func holdRevealLastsUntilTheNextTouch() {
        var gate = MenuRevealGate()
        gate.touchChanged(at: 0)
        gate.fidgetMovingChanged(true)
        _ = gate.checkHold(at: 3)
        gate.touchEnded()
        #expect(gate.mayShowMenu)

        gate.touchChanged(at: 5)
        #expect(!gate.isHoldRevealed)
        #expect(!gate.mayShowMenu)
    }

    @Test func liftingEarlyCancelsTheHold() {
        var gate = MenuRevealGate()
        gate.touchChanged(at: 0)
        gate.touchEnded()
        let held = gate.checkHold(at: 3)
        #expect(!held)
        #expect(!gate.isHoldRevealed)
    }
}

extension MenuRevealGateTests {

    @Test func aBlobByTheMenuButtonBlocksItEvenWhenSettled() {
        var gate = MenuRevealGate()
        gate.zoneBlockedChanged(true)
        #expect(!gate.mayShowMenu)
        gate.zoneBlockedChanged(false)
        #expect(gate.mayShowMenu)
    }

    @Test func holdingCannotRevealTheMenuOverABlockingBlob() {
        var gate = MenuRevealGate()
        gate.zoneBlockedChanged(true)
        gate.touchChanged(at: 0)
        let held = gate.checkHold(at: 5)
        #expect(!held)
        #expect(!gate.mayShowMenu)
    }

    @Test func aBlobArrivingByTheButtonHidesAHoldRevealedMenu() {
        var gate = MenuRevealGate()
        gate.touchChanged(at: 0)
        _ = gate.checkHold(at: 3)
        #expect(gate.mayShowMenu)
        gate.zoneBlockedChanged(true)
        #expect(!gate.mayShowMenu)
    }
}

@MainActor
struct IdleTrackerRevealTests {

    @Test func revealNowShowsTheMenuAndIgnoresFurtherMovesUntilUnpinned() {
        let tracker = IdleTracker()
        tracker.revealNow()
        #expect(tracker.isIdleAFK)

        tracker.userInteracted()                    // finger still moving
        #expect(tracker.isIdleAFK)

        tracker.unpin()                             // a fresh touch
        tracker.userInteracted()
        #expect(!tracker.isIdleAFK)
    }
}
