import SwiftUI
import Combine
import QuartzCore

// MARK: - Feedback

/// Everything the Dial makes you feel or hear. The model talks to this
/// instead of the managers directly so tests can record what it plays.
protocol DialFeedback: AnyObject {
    /// The dial drops into an ordinary notch.
    func tick(intensity: Double, sharpness: Double)
    /// The dial drops into the home notch under the big tick.
    func homeThunk(intensity: Double)
}

/// The real thing: one Core Haptics transient plus the procedural tick sound
/// per notch. There is deliberately no continuous rumble or whirr, so every
/// notch stays crisp on its own.
final class LiveDialFeedback: DialFeedback {
    func tick(intensity: Double, sharpness: Double) {
        HapticsManager.shared.playClick(intensity: intensity, sharpness: sharpness)
        SoundManager.shared.playDialTick(intensity: intensity, isHome: false)
    }

    func homeThunk(intensity: Double) {
        HapticsManager.shared.playClick(intensity: intensity, sharpness: 0.3)
        SoundManager.shared.playDialTick(intensity: intensity, isHome: true)
    }
}

// MARK: - Tuning

/// The knobs exposed in the debug tuning panel. `standard` is the shipped feel.
struct DialTuning: Equatable {
    /// How fast a flicked dial slows down (per second). Lower = longer coast.
    var coastFriction: Double = 3.0
    /// 0…0.9. How much the dial lingers on each notch while you drag it.
    var notchStickiness: Double = 0.55
    /// Strength of an ordinary notch click (0…1).
    var clickIntensity: Double = 0.75
    /// Crispness of an ordinary notch click (0…1). Higher = sharper tick.
    var clickSharpness: Double = 0.8
    /// Strength of the heavier thunk at the big (home) tick (0…1).
    var homeIntensity: Double = 1.0

    static let standard = DialTuning()
}

// MARK: - Model

/// A 24-notch rotary dial with a red finger dimple.
///
/// While dragging, the dial follows the finger 1:1 overall but lingers on each
/// notch and hops between them, so you see the detents as well as feel them.
/// A flick coasts, slows down, then drops neatly into the nearest notch. Each
/// notch gives one crisp click; the faster you turn, the slightly stronger and
/// brighter the clicks get. When notches come faster than the Taptic Engine can
/// play cleanly, some are skipped rather than blurred into a buzz. The home
/// notch under the big tick gives a heavier thunk and holds the dial a little
/// more firmly.
final class DialModel: ObservableObject {

    // MARK: Constants

    static let detentCount = 24
    static let detentStep = 2 * Double.pi / Double(detentCount)
    /// Where the big tick and the dimple's home sit, in degrees clockwise from 12 o'clock.
    static let homeTickDegrees = 225.0
    /// Index of the big tick in the 24-tick ring (counting clockwise from 12 o'clock).
    static let homeTickIndex = Int(homeTickDegrees / 15.0)
    /// Touches closer to the centre than this don't turn the dial.
    static let deadZoneRadius = 40.0
    /// Releases between the dead zone and this radius get a reduced flick.
    static let flickRampRadius = 80.0
    /// Fastest spin a flick can start (rad/s, about 6 turns a second).
    static let maxSpinSpeed = 40.0
    /// Below this speed a coasting dial drops into a notch (rad/s).
    static let captureSpeed = 2.5
    /// Closest two notch clicks are allowed to be (s). Matches the Taptic Engine's clean limit.
    static let minClickInterval = 0.04
    /// Speed at which clicks reach their strongest (rad/s).
    static let fullStrengthSpeed = 20.0

    // MARK: Published state

    /// Radians, clockwise. 0 means the dimple sits on the big tick.
    @Published private(set) var rotationAngle: Double = 0
    @Published private(set) var isDragging = false
    /// True while the dial is being touched, coasting or settling.
    @Published private(set) var isActive = false
    @Published var tuning = DialTuning.standard

    enum Phase: Equatable { case idle, dragging, coasting, settling }
    private(set) var phase: Phase = .idle
    private(set) var angularVelocity: Double = 0

    // MARK: Private state

    private let feedback: DialFeedback
    private let runsOwnClock: Bool
    private var displayLink: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval = 0

    /// Model time in seconds, advanced by frames and drag updates.
    private var clock: Double = 0
    private var lastClickTime: Double = -.infinity
    private var lastDetentIndex = 0

    /// Unwrapped finger rotation before notch stickiness is applied.
    private var freeAngle: Double = 0
    private var lastRawFingerAngle: Double?
    private var lastDragTime: Double?
    private var dragSpeed: Double = 0
    private var settleTarget: Double = 0

    init(feedback: DialFeedback = LiveDialFeedback(), runsOwnClock: Bool = true) {
        self.feedback = feedback
        self.runsOwnClock = runsOwnClock
    }

    deinit { displayLink?.invalidate() }

    // MARK: Geometry helpers

    /// Index of the notch the dial is currently sitting in or nearest to.
    static func detentIndex(for angle: Double) -> Int {
        Int((angle / detentStep).rounded())
    }

    static func isHome(_ index: Int) -> Bool {
        index % detentCount == 0
    }

    /// Clockwise angle of a point around `center`, in radians (screen coordinates, y down).
    static func angle(of point: CGPoint, around center: CGPoint) -> Double {
        atan2(Double(point.y - center.y), Double(point.x - center.x))
    }

    static func wrapToPi(_ value: Double) -> Double {
        var v = value.truncatingRemainder(dividingBy: 2 * .pi)
        if v > .pi { v -= 2 * .pi }
        if v < -.pi { v += 2 * .pi }
        return v
    }

    /// Stickiness used around a given notch: the home notch holds a little more firmly.
    func stickiness(near index: Int) -> Double {
        let base = max(0, min(tuning.notchStickiness, 0.9))
        return Self.isHome(index) ? min(base + 0.25, 0.9) : base
    }

    /// Maps the finger's free rotation to the dial's shown rotation. The result
    /// lingers near each notch and hops across the gaps, yet always moves the
    /// same way as the finger (it never runs backwards).
    func stickyAngle(for free: Double) -> Double {
        let n = Double(Self.detentCount)
        let s = stickiness(near: Self.detentIndex(for: free))
        return free - s * sin(n * free) / n
    }

    /// Inverse of `stickyAngle`, so a drag can pick the dial up wherever it is.
    func freeAngle(for shown: Double) -> Double {
        let n = Double(Self.detentCount)
        var u = shown
        for _ in 0..<12 {
            let s = stickiness(near: Self.detentIndex(for: u))
            let error = (u - s * sin(n * u) / n) - shown
            let slope = max(1 - s * cos(n * u), 0.1)
            u -= error / slope
        }
        return u
    }

    // MARK: Gestures

    func handleDragStarted(at point: CGPoint, dialCenter: CGPoint, time: Double = CACurrentMediaTime()) {
        isDragging = true
        phase = .dragging
        angularVelocity = 0
        dragSpeed = 0
        freeAngle = freeAngle(for: rotationAngle)
        lastRawFingerAngle = nil
        lastDragTime = time
        setActive(true)
        couple(to: point, center: dialCenter)
    }

    func handleDragUpdated(to point: CGPoint, dialCenter: CGPoint, time: Double = CACurrentMediaTime()) {
        guard isDragging else { return }
        let dt = max(time - (lastDragTime ?? time), 0)
        lastDragTime = time
        clock += dt

        guard let previous = lastRawFingerAngle else {
            couple(to: point, center: dialCenter)
            return
        }
        guard distance(point, dialCenter) >= Self.deadZoneRadius else {
            // Finger slid into the centre: let go of the dial until it comes back out.
            lastRawFingerAngle = nil
            dragSpeed = 0
            return
        }

        let raw = Self.angle(of: point, around: dialCenter)
        freeAngle += Self.wrapToPi(raw - previous)
        lastRawFingerAngle = raw

        let newAngle = stickyAngle(for: freeAngle)
        if dt > 0 {
            let instant = abs(newAngle - rotationAngle) / dt
            dragSpeed = dragSpeed * 0.6 + instant * 0.4
        }
        rotationAngle = newAngle
        processDetentCrossings(speed: dragSpeed)
    }

    func handleDragEnded(velocity: CGSize, touchPoint: CGPoint, dialCenter: CGPoint) {
        guard isDragging else { return }
        isDragging = false
        lastRawFingerAngle = nil

        let rx = Double(touchPoint.x - dialCenter.x)
        let ry = Double(touchPoint.y - dialCenter.y)
        let r = hypot(rx, ry)
        // Tangential speed of the finger turned into a spin (clockwise positive).
        var spin = (rx * Double(velocity.height) - ry * Double(velocity.width)) / max(r * r, 100)

        if r < Self.deadZoneRadius {
            spin = 0
        } else if r < Self.flickRampRadius {
            spin *= (r - Self.deadZoneRadius) / (Self.flickRampRadius - Self.deadZoneRadius)
        }
        angularVelocity = min(max(spin, -Self.maxSpinSpeed), Self.maxSpinSpeed)
        phase = .coasting
        startClockIfNeeded()
    }

    /// VoiceOver / accessibility: turn by whole notches.
    func nudge(by notches: Int) {
        guard notches != 0, !isDragging else { return }
        let target = (Double(Self.detentIndex(for: rotationAngle) + notches)) * Self.detentStep
        rotationAngle = target
        angularVelocity = 0
        phase = .idle
        processDetentCrossings(speed: 0, allowRapid: true)
    }

    func reset() {
        stopClock()
        rotationAngle = 0
        angularVelocity = 0
        isDragging = false
        phase = .idle
        lastDetentIndex = 0
        setActive(false)
    }

    // MARK: Simulation

    /// Advance coasting/settling by `dt` seconds. Called by the display link,
    /// or directly by tests (with `runsOwnClock: false`).
    func step(dt rawDt: Double) {
        let dt = min(max(rawDt, 0), 1.0 / 30.0)
        guard dt > 0 else { return }
        clock += dt

        switch phase {
        case .idle, .dragging:
            return

        case .coasting:
            angularVelocity *= exp(-max(tuning.coastFriction, 0) * dt)
            rotationAngle += angularVelocity * dt
            processDetentCrossings(speed: abs(angularVelocity))

            let nearIndex = Self.detentIndex(for: rotationAngle)
            let capture = Self.isHome(nearIndex) ? Self.captureSpeed * 1.6 : Self.captureSpeed
            if abs(angularVelocity) < capture {
                // Lean towards the notch it is heading into, so it doesn't climb back.
                let lookAhead = rotationAngle + angularVelocity * 0.05
                settleTarget = Double(Self.detentIndex(for: lookAhead)) * Self.detentStep
                phase = .settling
            }

        case .settling:
            // Critically damped pull into the notch: quick, no wobble.
            let stiffness = 500.0
            let damping = 2 * stiffness.squareRoot()
            let accel = stiffness * (settleTarget - rotationAngle) - damping * angularVelocity
            angularVelocity += accel * dt
            rotationAngle += angularVelocity * dt
            processDetentCrossings(speed: abs(angularVelocity))

            if abs(settleTarget - rotationAngle) < 0.0005 && abs(angularVelocity) < 0.02 {
                rotationAngle = settleTarget
                angularVelocity = 0
                phase = .idle
                stopClock()
                setActive(false)
            }
        }
    }

    // MARK: Clicks

    private func processDetentCrossings(speed: Double, allowRapid: Bool = false) {
        let index = Self.detentIndex(for: rotationAngle)
        guard index != lastDetentIndex else { return }

        let low = min(index, lastDetentIndex + (index > lastDetentIndex ? 1 : -1))
        let high = max(index, lastDetentIndex + (index > lastDetentIndex ? 1 : -1))
        let passedHome = (low...high).contains { Self.isHome($0) }
        lastDetentIndex = index

        // Too soon after the last click: skip this notch instead of blurring the two.
        guard allowRapid || clock - lastClickTime >= Self.minClickInterval else { return }
        lastClickTime = clock

        if passedHome {
            feedback.homeThunk(intensity: max(0, min(tuning.homeIntensity, 1)))
        } else {
            let (intensity, sharpness) = clickStrength(speed: speed)
            feedback.tick(intensity: intensity, sharpness: sharpness)
        }
    }

    /// Click strength for a given turning speed: a touch stronger and brighter when fast.
    func clickStrength(speed: Double) -> (intensity: Double, sharpness: Double) {
        let factor = min(max(speed / Self.fullStrengthSpeed, 0), 1)
        let intensity = tuning.clickIntensity * (0.8 + 0.2 * factor)
        let sharpness = tuning.clickSharpness + 0.15 * factor
        return (max(0, min(intensity, 1)), max(0, min(sharpness, 1)))
    }

    // MARK: Helpers

    private func couple(to point: CGPoint, center: CGPoint) {
        guard distance(point, center) >= Self.deadZoneRadius else { return }
        lastRawFingerAngle = Self.angle(of: point, around: center)
        freeAngle = freeAngle(for: rotationAngle)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        Double(hypot(a.x - b.x, a.y - b.y))
    }

    private func setActive(_ active: Bool) {
        if isActive != active { isActive = active }
    }

    private func startClockIfNeeded() {
        guard runsOwnClock, displayLink == nil else { return }
        lastFrameTimestamp = 0
        let link = CADisplayLink(target: self, selector: #selector(frame(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopClock() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        let dt = lastFrameTimestamp == 0 ? 1.0 / 60.0 : link.timestamp - lastFrameTimestamp
        lastFrameTimestamp = link.timestamp
        step(dt: dt)
    }
}
