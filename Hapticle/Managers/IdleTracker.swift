//
//  IdleTracker.swift
//  Hapticle
//

import SwiftUI
import Observation

@MainActor
@Observable

final class IdleTracker {
    /// True when the user has not touched the screen for the defined 3.5s threshold.
    var isIdleAFK: Bool = false
    
    private var afkTask: Task<Void, Never>?
    /// Set by `revealNow()`: keeps the idle state on through further touch
    /// moves until `unpin()` (the next fresh touch).
    private(set) var isPinned = false
    private let idleThresholdSeconds: Double = 0.75
    
    /// Called whenever ANY touch event occurs globally.
    func userInteracted() {
        guard !isPinned else { return }
        if isIdleAFK {
            // Instantly remove the visual AFK state
            withAnimation(.easeOut(duration: 0.2)) {
                self.isIdleAFK = false
            }
        }
        // Cancel the current timer so it doesn't fire while interacting
        afkTask?.cancel()
    }
    
    /// Called when the user lifts their finger off the screen.
    func restartTimer() {
        afkTask?.cancel()
        
        afkTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(idleThresholdSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            
            await MainActor.run {
                withAnimation(.easeInOut(duration: 1.2)) {
                    self.isIdleAFK = true
                }
            }
        }
    }

    /// Show the idle (menu) state immediately and keep it while the current
    /// touch continues, e.g. after holding the screen for a few seconds.
    func revealNow() {
        afkTask?.cancel()
        isPinned = true
        if !isIdleAFK {
            withAnimation(.easeInOut(duration: 0.3)) {
                self.isIdleAFK = true
            }
        }
    }

    /// Release a `revealNow()` so the next touch hides the menu again.
    func unpin() {
        isPinned = false
    }
}
