//
//  MagnetModel.swift
//  Hapticle
//
//  Created by Syauqi Auliya M on 02/07/26.
//

import SwiftUI
import Combine

// MARK: - Feedback

/// Everything the Magnet makes you feel or hear. The model talks to this
/// instead of the managers directly so tests can record what it plays.
protocol MagnetFeedback: AnyObject {
    /// The puck seats on the ring. `strength` is 0…1, from how hard it hit.
    func snapped(strength: Double)
    /// A seated puck is pulled off the ring.
    func brokeAway()
    /// A free puck bounces off a screen edge. `strength` is 0…1.
    func hitWall(strength: Double)
    /// Start the smooth pull rumble at `intensity`.
    func startPull(intensity: Double, sharpness: Double)
    func updatePull(intensity: Double, sharpness: Double)
    func stopPull()
}

/// The real thing: Core Haptics through `HapticsManager`, the procedural
/// clack through `SoundManager`.
final class LiveMagnetFeedback: MagnetFeedback {
    func snapped(strength: Double) {
        // Two-part clack: the full contact, then a crisp little rebound.
        HapticsManager.shared.playClick(intensity: strength, sharpness: 0.55)
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(MagnetClackSynth.reboundDelay)) {
            HapticsManager.shared.playClick(intensity: strength * 0.4, sharpness: 0.85)
        }
        SoundManager.shared.playMagnetClack(intensity: strength)
    }

    func brokeAway() {
        HapticsManager.shared.playClick(intensity: 0.6, sharpness: 0.9)
        SoundManager.shared.playMagnetClack(intensity: 0.25)
    }

    func hitWall(strength: Double) {
        HapticsManager.shared.playClick(intensity: strength, sharpness: 0.85)
        SoundManager.shared.playMagnetClack(intensity: strength * 0.4)
    }

    func startPull(intensity: Double, sharpness: Double) {
        HapticsManager.shared.startScalableContinuousFeedback(initialLevel: intensity, sharpness: sharpness)
    }

    func updatePull(intensity: Double, sharpness: Double) {
        HapticsManager.shared.updateContinuousFeedback(intensity: intensity, sharpness: sharpness)
    }

    func stopPull() {
        HapticsManager.shared.stopContinuousFeedback()
    }
}

// MARK: - Model

/// Real-time physics for the Magnet fidget: a steel puck and a MagSafe ring.
///
/// The ring is an attractor felt everywhere on screen: inverse square near the
/// band, with a strong floor further out, so a released puck is pulled back in
/// a quick, accelerating snap and seats centred on the raised ring. While
/// seated it can be slid around the ring; pulling the finger well off the ring
/// breaks it free. The screen edges push back so the puck never leaves.
///
/// Feel: one smooth haptic rumble while dragging that grows with the pull
/// (no buzzing tick trains or hum), and a metallic clack when it seats.
class MagnetModel: ObservableObject {

    // MARK: - Published Visual/Interaction State

    @Published var position: CGPoint = .zero   // puck center, relative to ring center
    @Published var isOnRing: Bool = true       // seated on the ring
    @Published var isDragging: Bool = false
    @Published var isPressed: Bool = false
    /// True from the first touch until the puck has come to rest on the ring.
    /// The menu stays hidden while this is true.
    @Published private(set) var isActive: Bool = false

    // MARK: - Tunable Physics Parameters

    @Published var mass: Double = 0.25
    @Published var damping: Double = 1.8            // low friction so flicked orbits persist

    @Published var fingerSpring: Double = 1400.0    // pulls the puck toward the finger while dragging
    /// Near-critical for the finger spring (c_crit = 2·√(k·m) ≈ 37), so the
    /// puck trails the finger with a smooth, weighty lag.
    @Published var dragDamping: Double = 30.0

    /// Radius the puck rests at: on top of the raised MagSafe ring, where
    /// the design places it (ring band spans 136–155pt).
    @Published var ringRadius: Double = 140.0

    /// Ring field: F = fieldGain / (d² + softening²) toward the band,
    /// clamped to [fieldFloor, fieldMax]. The high floor makes the return a
    /// quick snap (about 0.2–0.3s from anywhere on screen).
    @Published var fieldGain: Double = 2_200_000.0
    @Published var fieldSoftening: Double = 8.0
    @Published var fieldFloor: Double = 3_000.0
    @Published var fieldMax: Double = 35_000.0

    /// Seat hysteresis on |d| so contact doesn't chatter.
    @Published var contactDistance: Double = 10.0
    /// How far the finger must stretch from the ring before a seated puck
    /// breaks free — a deliberate pull, so nothing unseats by accident.
    @Published var releaseDistance: Double = 48.0

    @Published var bezelRepelDistance: Double = 32.0
    @Published var bezelRepelGain: Double = 900.0

    /// Half of `MagnetView.puckDiameter`; the hard on-screen containment margin.
    let knobRadius: Double = 35.0

    // MARK: - Motion State

    var velocity: CGVector = .zero
    var fingerPosition: CGPoint = .zero   // absolute canvas coordinates

    private var ringCenter: CGPoint = .zero
    private var canvasSize: CGSize = .zero

    private let feedback: MagnetFeedback
    private var displayLink: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval = 0
    /// Smoothed pull rumble level, so it glides instead of stepping.
    private var pullLevel: Double = 0
    private var isPullPlaying = false

    /// The near-band field is stiff, so each frame is split into sub-steps
    /// to keep the integration stable without softening the field.
    private let substeps = 4
    private let maxSpeed: Double = 5000.0

    /// Off in tests, which drive `step(dt:)` by hand.
    private let runsOwnClock: Bool

    init(feedback: MagnetFeedback = LiveMagnetFeedback(), runsOwnClock: Bool = true) {
        self.feedback = feedback
        self.runsOwnClock = runsOwnClock
        position = CGPoint(x: ringRadius, y: 0)   // 3 o'clock, as in the design
    }

    // MARK: - Setup

    /// Tell the model where the ring lives in the view's coordinate space.
    func configure(canvasSize: CGSize) {
        self.canvasSize = canvasSize
        ringCenter = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
    }

    // MARK: - Gesture Handlers

    func handleDragStarted(at point: CGPoint) {
        isDragging = true
        isPressed = true
        isActive = true
        fingerPosition = point
        pullLevel = targetPullTension()
        let feel = Self.pullHaptic(tension: pullLevel)
        feedback.startPull(intensity: feel.intensity, sharpness: feel.sharpness)
        isPullPlaying = true
        startDisplayLink()
    }

    func handleDragUpdated(to point: CGPoint) {
        fingerPosition = point
    }

    func handleDragEnded() {
        isDragging = false
        isPressed = false
        // Momentum carries; the field takes over and snaps it home.
    }

    // MARK: - Simulation

    private func startDisplayLink() {
        guard runsOwnClock, displayLink == nil else { return }
        lastFrameTimestamp = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(displayLinkFired))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastFrameTimestamp = 0
    }

    @objc private func displayLinkFired(link: CADisplayLink) {
        var frameDt = link.timestamp - lastFrameTimestamp
        if frameDt <= 0 || frameDt > 0.1 { frameDt = 1.0 / 60.0 }
        lastFrameTimestamp = link.timestamp
        step(dt: frameDt)
    }

    /// Advance the simulation by one frame. The display link calls it on
    /// device; tests call it directly to drive the physics deterministically.
    func step(dt frameDt: Double) {
        let dt = frameDt / Double(substeps)
        for _ in 0..<substeps {
            var force = ringFieldForce() + bezelRepulsionForce()
            if isDragging {
                let fingerLocal = CGPoint(x: fingerPosition.x - ringCenter.x,
                                          y: fingerPosition.y - ringCenter.y)
                force += CGVector(dx: fingerSpring * (fingerLocal.x - position.x),
                                  dy: fingerSpring * (fingerLocal.y - position.y))
            }
            let friction = isDragging ? dragDamping : damping
            force += CGVector(dx: -friction * velocity.dx, dy: -friction * velocity.dy)
            if !isOnRing { force += approachRadialDamping() }
            integrate(force: force, dt: dt)
            clampToScreen()
            // Seated = bead on a wire: the ring holds the puck exactly,
            // so slides are perfect circles.
            if isOnRing { seatOnBand() }
            updateSeatState()
        }

        drivePullHaptic(dt: frameDt)
        maybeSleep()
    }

    // MARK: - The Field

    /// Attraction toward the nearest point of the ring, felt everywhere.
    private func ringFieldForce() -> CGVector {
        let r = hypot(position.x, position.y)
        // Dead centre has no nearest point; head for 3 o'clock.
        let er = r > 0.001 ? CGVector(dx: position.x / r, dy: position.y / r) : CGVector(dx: 1, dy: 0)

        let d = r - ringRadius
        var magnitude = fieldGain / (d * d + fieldSoftening * fieldSoftening)
        magnitude = min(max(magnitude, fieldFloor), fieldMax)

        let towardBand: Double = d >= 0 ? -1 : 1
        return CGVector(dx: er.dx * magnitude * towardBand,
                        dy: er.dy * magnitude * towardBand)
    }

    /// The screen edges push back, harder the closer the puck gets.
    private func bezelRepulsionForce() -> CGVector {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return .zero }
        let absX = ringCenter.x + position.x
        let absY = ringCenter.y + position.y

        func repel(_ distance: Double) -> Double {
            guard distance < bezelRepelDistance, distance > 0 else { return 0 }
            return bezelRepelGain / (distance * distance)
        }

        let maxForce = bezelRepelGain / 16.0
        var fx = repel(absX) - repel(canvasSize.width - absX)
        var fy = repel(absY) - repel(canvasSize.height - absY)
        fx = max(-maxForce, min(maxForce, fx))
        fy = max(-maxForce, min(maxForce, fy))
        return CGVector(dx: fx, dy: fy)
    }

    /// Near-critical damping of radial speed close to the ring, so the arrival
    /// lands once instead of ringing.
    private func approachRadialDamping() -> CGVector {
        let r = hypot(position.x, position.y)
        guard r > 0.001 else { return .zero }
        let d = abs(r - ringRadius)
        guard d < 48 else { return .zero }

        let kLocal = 2 * fieldGain / max(d * d * d, pow(fieldSoftening, 3))
        let cR = min(2 * (mass * kLocal).squareRoot(), 8)
        let er = CGVector(dx: position.x / r, dy: position.y / r)
        let radialSpeed = velocity.dx * er.dx + velocity.dy * er.dy
        return CGVector(dx: -cR * radialSpeed * er.dx, dy: -cR * radialSpeed * er.dy)
    }

    /// Hard constraint while seated: project onto the ring and strip the
    /// radial velocity, keeping the tangential part for slides.
    private func seatOnBand() {
        let r = hypot(position.x, position.y)
        let er = r > 0.001 ? CGVector(dx: position.x / r, dy: position.y / r) : CGVector(dx: 1, dy: 0)
        position = CGPoint(x: er.dx * ringRadius, y: er.dy * ringRadius)
        let radialSpeed = velocity.dx * er.dx + velocity.dy * er.dy
        velocity.dx -= er.dx * radialSpeed
        velocity.dy -= er.dy * radialSpeed
    }

    /// Signed distance of the finger from the ring — the escape gauge while seated.
    private func fingerBandStretch() -> Double {
        let fx = fingerPosition.x - ringCenter.x
        let fy = fingerPosition.y - ringCenter.y
        return hypot(fx, fy) - ringRadius
    }

    // MARK: - Integration & Containment

    private func integrate(force: CGVector, dt: Double) {
        let m = max(mass, 0.01)
        velocity.dx += (force.dx / m) * dt
        velocity.dy += (force.dy / m) * dt

        let speed = hypot(velocity.dx, velocity.dy)
        if speed > maxSpeed {
            velocity.dx *= maxSpeed / speed
            velocity.dy *= maxSpeed / speed
        }

        position.x += velocity.dx * dt
        position.y += velocity.dy * dt
    }

    /// Hard backstop under the edge field: the puck can never leave the screen.
    private func clampToScreen() {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return }
        let minX = knobRadius - ringCenter.x
        let maxX = canvasSize.width - knobRadius - ringCenter.x
        let minY = knobRadius - ringCenter.y
        let maxY = canvasSize.height - knobRadius - ringCenter.y

        var impact: Double = 0

        if position.x < minX {
            position.x = minX
            if velocity.dx < 0 {
                impact = max(impact, -velocity.dx)
                velocity.dx = isDragging ? 0 : -velocity.dx * 0.3
            }
        } else if position.x > maxX {
            position.x = maxX
            if velocity.dx > 0 {
                impact = max(impact, velocity.dx)
                velocity.dx = isDragging ? 0 : -velocity.dx * 0.3
            }
        }

        if position.y < minY {
            position.y = minY
            if velocity.dy < 0 {
                impact = max(impact, -velocity.dy)
                velocity.dy = isDragging ? 0 : -velocity.dy * 0.3
            }
        } else if position.y > maxY {
            position.y = maxY
            if velocity.dy > 0 {
                impact = max(impact, velocity.dy)
                velocity.dy = isDragging ? 0 : -velocity.dy * 0.3
            }
        }

        if !isDragging, impact > 250 {
            feedback.hitWall(strength: min(impact / 800, 1.0))
        }
    }

    // MARK: - Seat / Release

    /// How hard a snap feels and sounds, from the radial speed at contact.
    /// A gentle seat is still a clear clack; a fast snap is a full one.
    static func snapStrength(impactSpeed: Double) -> Double {
        min(0.5 + max(impactSpeed, 0) / 3000, 1.0)
    }

    private func updateSeatState() {
        if isOnRing {
            // Only a deliberate pull past the escape stretch unseats it.
            guard isDragging, abs(fingerBandStretch()) > releaseDistance else { return }
            isOnRing = false
            feedback.brokeAway()
        } else {
            let r = hypot(position.x, position.y)
            guard abs(r - ringRadius) < contactDistance else { return }
            // Don't re-latch while the finger still holds it past the stretch.
            if isDragging, abs(fingerBandStretch()) > releaseDistance { return }

            let er = r > 0.001 ? CGVector(dx: position.x / r, dy: position.y / r) : CGVector(dx: 1, dy: 0)
            let impactSpeed = abs(velocity.dx * er.dx + velocity.dy * er.dy)
            isOnRing = true
            seatOnBand() // inelastic capture: the clack absorbs the radial energy
            feedback.snapped(strength: Self.snapStrength(impactSpeed: impactSpeed))
        }
    }

    // MARK: - Pull Haptic

    /// Smooth rumble felt while dragging: a light hum at first touch that
    /// grows stronger and a little tighter as the pull builds. Haptic only.
    static func pullHaptic(tension: Double) -> (intensity: Double, sharpness: Double) {
        let t = min(max(tension, 0), 1)
        return (intensity: 0.12 + 0.6 * pow(t, 1.4),
                sharpness: 0.15 + 0.3 * t)
    }

    /// 0…1. Seated: how far the finger has stretched toward breaking free.
    /// Free: how strongly the ring is pulling at the puck.
    private func targetPullTension() -> Double {
        if isOnRing {
            return min(abs(fingerBandStretch()) / max(releaseDistance, 1), 1)
        }
        let field = ringFieldForce()
        return pow(min(hypot(field.dx, field.dy) / fieldMax, 1), 0.5)
    }

    private func drivePullHaptic(dt: Double) {
        guard isPullPlaying else { return }
        // Follow the pull while held; fade out quickly once let go.
        let target = isDragging ? targetPullTension() : 0
        let rate = isDragging ? 18.0 : 14.0
        pullLevel += (target - pullLevel) * (1 - exp(-rate * dt))

        if !isDragging, pullLevel < 0.02 {
            feedback.stopPull()
            isPullPlaying = false
            return
        }
        let feel = Self.pullHaptic(tension: pullLevel)
        let fadeOut = isDragging ? 1 : min(pullLevel / 0.2, 1)
        feedback.updatePull(intensity: feel.intensity * fadeOut, sharpness: feel.sharpness)
    }

    // MARK: - Rest

    private func maybeSleep() {
        guard !isDragging, isOnRing else { return }
        guard hypot(velocity.dx, velocity.dy) < 2 else { return }

        seatOnBand()
        velocity = .zero
        if isPullPlaying {
            feedback.stopPull()
            isPullPlaying = false
        }
        stopDisplayLink()
        isActive = false
    }
}

private extension CGVector {
    static func + (lhs: CGVector, rhs: CGVector) -> CGVector {
        CGVector(dx: lhs.dx + rhs.dx, dy: lhs.dy + rhs.dy)
    }

    static func += (lhs: inout CGVector, rhs: CGVector) {
        lhs = lhs + rhs
    }
}
