import Testing
import Foundation
import CoreGraphics
@testable import Hapticle

/// Records what the dial asks to play, instead of buzzing a phone.
final class RecordingDialFeedback: DialFeedback {
    enum Event: Equatable {
        case tick(intensity: Double, sharpness: Double)
        case home(intensity: Double)
    }
    private(set) var events: [Event] = []

    var ticks: [(intensity: Double, sharpness: Double)] {
        events.compactMap { if case let .tick(i, s) = $0 { return (i, s) } else { return nil } }
    }
    var homeCount: Int {
        events.filter { if case .home = $0 { return true } else { return false } }.count
    }

    func tick(intensity: Double, sharpness: Double) { events.append(.tick(intensity: intensity, sharpness: sharpness)) }
    func homeThunk(intensity: Double) { events.append(.home(intensity: intensity)) }
}

@MainActor
struct DialModelTests {
    let center = CGPoint(x: 160, y: 160)
    let step = DialModel.detentStep

    private func makeModel() -> (DialModel, RecordingDialFeedback) {
        let feedback = RecordingDialFeedback()
        return (DialModel(feedback: feedback, runsOwnClock: false), feedback)
    }

    /// Finger position at `angle` (clockwise from 3 o'clock) on a circle of `radius`.
    private func point(_ angle: Double, radius: Double = 120) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    /// Drag the finger from `start` through `sweep` radians in `steps` updates spread over `duration` seconds.
    @discardableResult
    private func drag(_ model: DialModel, from start: Double = 0, sweep: Double, steps: Int, duration: Double,
                      radius: Double = 120, release: Bool = true) -> Double {
        var time = 100.0
        model.handleDragStarted(at: point(start, radius: radius), dialCenter: center, time: time)
        for i in 1...steps {
            time += duration / Double(steps)
            model.handleDragUpdated(to: point(start + sweep * Double(i) / Double(steps), radius: radius),
                                    dialCenter: center, time: time)
        }
        if release {
            model.handleDragEnded(velocity: .zero, touchPoint: point(start + sweep, radius: radius), dialCenter: center)
        }
        return time
    }

    private func runUntilIdle(_ model: DialModel, maxSeconds: Double = 10) {
        var t = 0.0
        while model.phase != .idle && t < maxSeconds {
            model.step(dt: 1.0 / 60.0)
            t += 1.0 / 60.0
        }
    }

    // MARK: - Clicks per notch

    @Test func slowFullTurnClicksOncePerNotchWithOneHomeThunk() {
        let (model, feedback) = makeModel()
        // One full clockwise turn over 4 s: 6 notches a second, well under the click limit.
        drag(model, sweep: 2 * .pi, steps: 480, duration: 4)
        runUntilIdle(model)

        #expect(feedback.events.count == DialModel.detentCount)
        #expect(feedback.homeCount == 1)
        if case .home = feedback.events.last {} else { Issue.record("last notch of a full turn should be home") }
        #expect(abs(model.rotationAngle - 2 * .pi) < 0.001)
    }

    @Test func dragPastHalfATurnKeepsGoingInsteadOfJumpingBack() {
        let (model, _) = makeModel()
        drag(model, sweep: 1.5 * .pi, steps: 300, duration: 3, release: false)
        #expect(model.rotationAngle > 1.4 * .pi)
        #expect(model.rotationAngle < 1.6 * .pi)
    }

    @Test func turningBackwardsAlsoClicks() {
        let (model, feedback) = makeModel()
        drag(model, sweep: -3 * step, steps: 60, duration: 1)
        runUntilIdle(model)
        #expect(feedback.events.count == 3)
        #expect(abs(model.rotationAngle + 3 * step) < 0.001)
    }

    @Test func homeThunkIsHeavierThanAnOrdinaryTick() {
        let model = DialModel(feedback: RecordingDialFeedback(), runsOwnClock: false)
        let ordinary = model.clickStrength(speed: 0)
        #expect(model.tuning.homeIntensity > ordinary.intensity)
    }

    @Test func fasterTurningGivesStrongerAndBrighterClicks() {
        let model = DialModel(feedback: RecordingDialFeedback(), runsOwnClock: false)
        let slow = model.clickStrength(speed: 1)
        let fast = model.clickStrength(speed: 30)
        #expect(fast.intensity > slow.intensity)
        #expect(fast.sharpness > slow.sharpness)
        #expect(fast.intensity <= 1 && fast.sharpness <= 1)
    }

    @Test func fastSpinSkipsNotchesRatherThanCrowdingClicks() {
        let (model, feedback) = makeModel()
        // Three full turns in half a second: 144 notches a second, far past the Taptic Engine's clean rate.
        drag(model, sweep: 6 * .pi, steps: 30, duration: 0.5)
        let maxAllowed = Int(0.5 / DialModel.minClickInterval) + 1
        #expect(feedback.events.count <= maxAllowed)
        #expect(feedback.events.count >= maxAllowed / 2)
    }

    // MARK: - Coasting and settling

    @Test func flickCoastsThenSettlesExactlyOnANotch() {
        let (model, feedback) = makeModel()
        model.handleDragStarted(at: point(0), dialCenter: center, time: 0)
        // Tangential flick at the 3 o'clock edge: moving down = clockwise.
        model.handleDragEnded(velocity: CGSize(width: 0, height: 1500), touchPoint: point(0), dialCenter: center)
        #expect(model.phase == .coasting)
        #expect(model.isActive)

        runUntilIdle(model)

        #expect(model.phase == .idle)
        #expect(!model.isActive)
        #expect(model.rotationAngle > 2 * step)          // it really coasted
        let notches = model.rotationAngle / step
        #expect(abs(notches - notches.rounded()) < 0.001) // and landed on a notch
        #expect(!feedback.events.isEmpty)
    }

    @Test func releasingWithoutAFlickDropsIntoTheNearestNotchQuickly() {
        let (model, _) = makeModel()
        drag(model, sweep: 0.3 * step, steps: 10, duration: 0.3)
        runUntilIdle(model, maxSeconds: 0.6)
        #expect(model.phase == .idle)
        #expect(abs(model.rotationAngle) < 0.001)
    }

    @Test func lowerCoastFrictionSpinsFurther() {
        func distance(friction: Double) -> Double {
            let (model, _) = makeModel()
            model.tuning.coastFriction = friction
            model.handleDragStarted(at: point(0), dialCenter: center, time: 0)
            model.handleDragEnded(velocity: CGSize(width: 0, height: 1500), touchPoint: point(0), dialCenter: center)
            runUntilIdle(model)
            return model.rotationAngle
        }
        #expect(distance(friction: 1.5) > distance(friction: 6))
    }

    // MARK: - Touch handling

    @Test func centreDeadZoneDoesNotTurnTheDial() {
        let (model, feedback) = makeModel()
        drag(model, sweep: .pi, steps: 60, duration: 1, radius: 20, release: false)
        #expect(model.rotationAngle == 0)
        #expect(feedback.events.isEmpty)
    }

    @Test func flickFromTheCentreDoesNotSpin() {
        let (model, _) = makeModel()
        model.handleDragStarted(at: point(0, radius: 20), dialCenter: center, time: 0)
        model.handleDragEnded(velocity: CGSize(width: 0, height: 3000), touchPoint: point(0, radius: 20), dialCenter: center)
        #expect(model.angularVelocity == 0)
    }

    @Test func stayingActiveUntilSettledKeepsTheMenuAway() {
        let (model, _) = makeModel()
        #expect(!model.isActive)
        model.handleDragStarted(at: point(0), dialCenter: center, time: 0)
        #expect(model.isActive)
        model.handleDragEnded(velocity: CGSize(width: 0, height: 800), touchPoint: point(0), dialCenter: center)
        model.step(dt: 1.0 / 60.0)
        #expect(model.isActive)
        runUntilIdle(model)
        #expect(!model.isActive)
    }

    // MARK: - Notch stickiness

    @Test func stickinessNeverRunsBackwardsAndIsReversible() {
        let model = DialModel(feedback: RecordingDialFeedback(), runsOwnClock: false)
        var previous = model.stickyAngle(for: -1)
        var u = -1.0
        while u < 1 {
            u += 0.001
            let shown = model.stickyAngle(for: u)
            #expect(shown >= previous - 1e-9)
            #expect(abs(model.freeAngle(for: shown) - u) < 1e-6)
            previous = shown
        }
    }

    @Test func dialLingersOnNotchesWhileDragging() {
        let model = DialModel(feedback: RecordingDialFeedback(), runsOwnClock: false)
        // Moving the finger a quarter notch from a notch moves the dial less than that.
        let quarter = step / 4
        #expect(model.stickyAngle(for: quarter) < quarter)
        // Halfway between notches the dial is exactly where the finger is.
        #expect(abs(model.stickyAngle(for: step / 2) - step / 2) < 1e-9)
        // The home notch holds a little more firmly.
        #expect(model.stickiness(near: 0) > model.stickiness(near: 1))
    }

    @Test func accessibilityNudgeMovesOneNotchAndClicks() {
        let (model, feedback) = makeModel()
        model.nudge(by: 1)
        #expect(abs(model.rotationAngle - step) < 1e-9)
        #expect(feedback.events.count == 1)
        model.nudge(by: -1)
        #expect(abs(model.rotationAngle) < 1e-9)
        #expect(feedback.homeCount == 1)
    }

    @Test func bigTickSitsWhereTheDesignPutsIt() {
        // 225° clockwise from 12 o'clock is about 7:30.
        #expect(DialModel.homeTickIndex == 15)
        #expect(DialModel.detentCount == 24)
    }
}

struct DialTickSynthTests {
    private func peak(_ sample: (Float) -> Float, from start: Float, to end: Float) -> Float {
        var maxValue: Float = 0
        var t = start
        while t < end {
            maxValue = max(maxValue, abs(sample(t)))
            t += 1 / 44_100
        }
        return maxValue
    }

    @Test func tickIsShortAndEndsInSilence() {
        let tick = { (t: Float) in DialTickSynth.tickSample(at: t, intensity: 1, noise: 0) }
        #expect(DialTickSynth.tickDuration <= 0.04)
        #expect(DialTickSynth.tickSample(at: DialTickSynth.tickDuration, intensity: 1, noise: 1) == 0)
        #expect(DialTickSynth.tickSample(at: -0.001, intensity: 1, noise: 1) == 0)
        #expect(peak(tick, from: 0, to: 0.005) > 0.2)
        #expect(peak(tick, from: DialTickSynth.tickDuration - 0.001, to: DialTickSynth.tickDuration) < 0.01)
    }

    @Test func tickIsShorterThanTheGapBetweenClicksSoTicksNeverOverlapIntoABuzz() {
        #expect(Double(DialTickSynth.tickDuration) < DialModel.minClickInterval)
    }

    @Test func thunkIsLongerAndEndsInSilence() {
        let thunk = { (t: Float) in DialTickSynth.thunkSample(at: t, intensity: 1, noise: 0) }
        #expect(DialTickSynth.thunkDuration > DialTickSynth.tickDuration)
        #expect(DialTickSynth.thunkSample(at: DialTickSynth.thunkDuration, intensity: 1, noise: 1) == 0)
        #expect(peak(thunk, from: DialTickSynth.thunkDuration - 0.001, to: DialTickSynth.thunkDuration) < 0.01)
        // Still sounding after an ordinary tick has finished: a rounder, heavier note.
        #expect(peak(thunk, from: 0.035, to: 0.045) > 0.05)
    }

    @Test func soundsScaleWithIntensityAndNeverClip() {
        #expect(abs(DialTickSynth.tickSample(at: 0.001, intensity: 0.3, noise: 1))
                < abs(DialTickSynth.tickSample(at: 0.001, intensity: 1, noise: 1)))
        #expect(DialTickSynth.tickSample(at: 0.001, intensity: 0, noise: 1) == 0)
        var t: Float = 0
        while t < DialTickSynth.thunkDuration {
            #expect(abs(DialTickSynth.tickSample(at: t, intensity: 5, noise: 1)) <= 1)
            #expect(abs(DialTickSynth.thunkSample(at: t, intensity: 5, noise: 1)) <= 1)
            t += 0.0005
        }
    }
}
