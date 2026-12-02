import SwiftUI

struct ContentView: View {
    @State private var activeFidget: FidgetID = .dial // Default start on the dial
    @State private var isMenuVisible = true
    @State private var menuHideTimer: Timer?
    @State private var isDialActive = false
    @State private var isMagnetActive = false
    @State private var blobMenuGate = MenuRevealGate()
    @State private var holdRevealTimer: Timer?
    @State private var isMenuOpen = false
    
    @State private var idleTracker = IdleTracker()
    
    var body: some View {
        ZStack {
            // Background Canvas
            Color.fidgetPrimary
                .ignoresSafeArea()
            
            // 1. The Active Fidget View
            Group {
                switch activeFidget {
                case .pen:
                    PenView()
                case .dial:
                    DialView(onInteractionChange: { active in
                        isDialActive = active
                        if active {
                            triggerInteraction()
                        } else {
                            endInteraction()
                        }
                    })
                case .ticket:
                    TicketView()
                case .magnet:
                    MagnetView(onInteractionChange: { active in
                        isMagnetActive = active
                        if active {
                            triggerInteraction()
                        } else {
                            endInteraction()
                        }
                    })
                case .blob:
                    BlobView(onInteractionChange: blobMovingChanged,
                             onMenuZoneChange: blobMenuZoneChanged)
                case .bubbleWrap:
                    BubbleWrapView(isCovered: isMenuOpen)
                }
            }
            .transition(.opacity) // Smooth opacity shift between features
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if activeFidget == .blob {
                            blobTouchChanged()
                        } else {
                            triggerInteraction()
                        }
                    }
                    .onEnded { _ in
                        if activeFidget == .blob {
                            blobTouchEnded()
                        } else if !isDialActive && !isMagnetActive {
                            // Only schedule menu to reappear if the dial/magnet isn't still actively moving
                            endInteraction()
                        }
                    }
            )
            
            // 2. Global Bottom-Anchored Radial Selector
            RadialMenuView(
                isMenuVisible: $isMenuVisible,
                onSelect: { selectedFidget in
                    withAnimation(.spring(duration: 0.32, bounce: 0)) {
                        activeFidget = selectedFidget
                    }
                },
                onOpenChange: { open in isMenuOpen = open }
            )
            .ignoresSafeArea() // 👈 Add this directly to the instance!
        }
        // 2. Inject into the environment for RadialMenuView to read
        .environment(idleTracker)
        // 3. Start the AFK countdown when the app first launches
        .onAppear {
            idleTracker.restartTimer()
        }
    }
    
    private func triggerInteraction() {
        menuHideTimer?.invalidate()
        menuHideTimer = nil
        if isMenuVisible {
            withAnimation(.easeInOut(duration: 0.2)) {
                isMenuVisible = false
            }
        }
        idleTracker.userInteracted()
    }
    
    // MARK: - Blob menu
    // The menu stays hidden until every blob has settled clear of the tiles
    // around the menu button, or until the screen
    // has been held for `MenuRevealGate.holdToRevealSeconds`.

    private func blobTouchChanged() {
        if blobMenuGate.touchChanged(at: CACurrentMediaTime()) {
            idleTracker.unpin()
            holdRevealTimer?.invalidate()
            holdRevealTimer = Timer.scheduledTimer(withTimeInterval: MenuRevealGate.holdToRevealSeconds,
                                                   repeats: false) { _ in
                if blobMenuGate.checkHold(at: CACurrentMediaTime()) { revealMenuNow() }
            }
        }
        if !blobMenuGate.isHoldRevealed { triggerInteraction() }
    }

    private func blobTouchEnded() {
        blobMenuGate.touchEnded()
        holdRevealTimer?.invalidate()
        holdRevealTimer = nil
        if !blobMenuGate.isHoldRevealed && blobMenuGate.mayShowMenu { endInteraction() }
    }

    private func blobMovingChanged(_ moving: Bool) {
        blobMenuGate.fidgetMovingChanged(moving)
        guard !blobMenuGate.isHoldRevealed else { return }
        if moving {
            triggerInteraction()
        } else if blobMenuGate.mayShowMenu {
            endInteraction()
        }
    }

    /// A blob resting on the tiles around the menu button keeps the menu away,
    /// even one revealed by holding, until those tiles are clear.
    private func blobMenuZoneChanged(_ occupied: Bool) {
        blobMenuGate.zoneBlockedChanged(occupied)
        if occupied {
            idleTracker.unpin()
            triggerInteraction()
        } else if blobMenuGate.mayShowMenu {
            endInteraction()
        }
    }

    private func revealMenuNow() {
        menuHideTimer?.invalidate()
        menuHideTimer = nil
        withAnimation(.easeInOut(duration: 0.3)) {
            isMenuVisible = true
        }
        idleTracker.revealNow()
    }

    private func endInteraction() {
        menuHideTimer?.invalidate()
        menuHideTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { _ in
            withAnimation(.easeInOut(duration: 0.3)) {
                isMenuVisible = true
            }
        }
        idleTracker.restartTimer()
    }
}

#Preview ("English") {
    ContentView()
        .environment(\.locale, Locale(identifier: "en"))

}

#Preview ("Indo") {
    ContentView()
        .environment(\.locale, Locale(identifier: "id"))

}

#Preview ("japanese") {
    ContentView()
        .environment(\.locale, Locale(identifier: "ja"))

}
