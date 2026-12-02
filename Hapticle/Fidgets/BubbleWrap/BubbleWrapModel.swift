//
//  BubbleWrapModel.swift
//  Hapticle
//
//  State for the Bubble Wrap fidget: which bubbles are popped, popping
//  under a tap or a swipe, and refilling the sheet once it is all popped.
//

import Foundation
import CoreGraphics
import Combine

/// Tuning for the Bubble Wrap feel, kept in one place.
enum BubbleWrapConfig {
    /// One crisp tap per pop. High sharpness, no continuous rumble.
    static let popIntensity: Double = 0.85
    static let popSharpness: Double = 0.95
    /// A single soft tap when the sheet starts to re-inflate.
    static let refillIntensity: Double = 0.35
    static let refillSharpness: Double = 0.3
    /// Pause after the last pop before the sheet refills.
    static let refillDelay: TimeInterval = 0.8
    /// Per-bubble stagger of the refill wave (row + column steps).
    static let refillWaveStep: Double = 0.025
}

/// What a pop or refill should feel and sound like. Tests swap in a
/// recorder; the app uses `DeviceBubbleWrapFeedback`.
protocol BubbleWrapFeedback {
    /// `count` bubbles popped in the same touch event. Plays once, not
    /// `count` times, so a fast swipe never stacks into a buzz.
    func pop(count: Int)
    func refill()
}

struct DeviceBubbleWrapFeedback: BubbleWrapFeedback {
    func pop(count: Int) {
        HapticsManager.shared.playClick(intensity: BubbleWrapConfig.popIntensity,
                                        sharpness: BubbleWrapConfig.popSharpness)
        // One haptic per event (never a buzz); the sound crackles on a swipe.
        if count > 1 {
            BubblePopPlayer.shared.playBurst(count: count)
        } else {
            BubblePopPlayer.shared.play(volume: 0.9)
        }
    }

    func refill() {
        HapticsManager.shared.playClick(intensity: BubbleWrapConfig.refillIntensity,
                                        sharpness: BubbleWrapConfig.refillSharpness)
    }
}

final class BubbleWrapModel: ObservableObject {
    /// Runs `action` after `delay` seconds. Tests replace it to control time.
    typealias Scheduler = (_ delay: TimeInterval, _ action: @escaping () -> Void) -> Void

    @Published private(set) var grid = BubbleGrid(size: .zero)
    @Published private(set) var popped: Set<Int> = []
    /// Bumps each time the sheet refills; the view uses it to run the wave.
    @Published private(set) var refillCount = 0
    /// True between the last pop and the refill.
    private(set) var isRefillPending = false

    private let feedback: BubbleWrapFeedback
    private let schedule: Scheduler
    private var lastTouch: CGPoint?

    init(feedback: BubbleWrapFeedback = DeviceBubbleWrapFeedback(),
         scheduler: Scheduler? = nil) {
        self.feedback = feedback
        self.schedule = scheduler ?? { delay, action in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
        }
    }

    var remaining: Int { grid.count - popped.count }
    var isTouching: Bool { lastTouch != nil }

    func isPopped(_ index: Int) -> Bool { popped.contains(index) }

    /// Lay the sheet out for the screen. Keeps what's popped if the size
    /// hasn't changed.
    func layout(in size: CGSize) {
        guard size != grid.size else { return }
        grid = BubbleGrid(size: size)
        popped = popped.filter { $0 < grid.count }
    }

    // MARK: Touch

    func touchBegan(at point: CGPoint) {
        lastTouch = point
        pop(grid.indices(from: point, to: point))
    }

    func touchMoved(to point: CGPoint) {
        guard let last = lastTouch else {
            touchBegan(at: point)
            return
        }
        lastTouch = point
        pop(grid.indices(from: last, to: point))
    }

    func touchEnded() {
        lastTouch = nil
    }

    // MARK: Popping and refilling

    private func pop(_ indices: [Int]) {
        guard !isRefillPending else { return }
        let fresh = indices.filter { !popped.contains($0) }
        guard !fresh.isEmpty else { return }
        popped.formUnion(fresh)
        feedback.pop(count: fresh.count)

        if grid.count > 0, popped.count == grid.count {
            isRefillPending = true
            schedule(BubbleWrapConfig.refillDelay) { [weak self] in
                self?.refill()
            }
        }
    }

    /// Re-inflate every bubble.
    func refill() {
        isRefillPending = false
        guard !popped.isEmpty else { return }
        popped.removeAll()
        refillCount += 1
        feedback.refill()
    }
}
