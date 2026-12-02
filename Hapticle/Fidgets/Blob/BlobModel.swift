import SwiftUI
import Combine

// MARK: - Blob Entity

/// One blob on the canvas. At rest it's a circle of `radius` at `center`.
/// When stretched (or wobbling) it grows a second, equal-sized lobe at
/// `center + stretch`, and the view draws the two joined by a neck — a peanut.
struct BlobEntity: Identifiable, Equatable {
    var id = UUID()
    var center: CGPoint
    var radius: CGFloat = BlobModel.Tuning.radius
    /// Free drift of the whole blob (pt/s) — split recoil, wall bounces.
    var velocity: CGVector = .zero
    /// Lobe offset from `center` (pt). Zero when the blob is a plain circle.
    var stretch: CGVector = .zero
    /// Rate of change of `stretch` (pt/s), so a released peanut boings back.
    var stretchVelocity: CGVector = .zero

    var lobe: CGPoint { center.offset(by: stretch) }
    var stretchLength: CGFloat { stretch.length }

    var isAtRest: Bool {
        velocity.length < 0.5 && stretch.length < 0.3 && stretchVelocity.length < 0.5
    }
}

// MARK: - BlobModel

/// Physics + haptics model for the Blob (viscous mitosis) fidget — HO.md §3.5.
///
/// Grab a blob and pull: the part you hold becomes a lobe that follows your
/// finger through thick, viscous resistance while the rest stays anchored,
/// so the blob stretches into a peanut whose neck thins as it lengthens.
/// Pull past `splitDistance` and it undergoes mitosis — it pops into two blobs
/// the same size as the original. Let go early and it boings back together,
/// settling halfway along the pull (that's how you move a blob). Stretch a
/// blob onto another and they merge back into one.
final class BlobModel: ObservableObject {

    // MARK: - Tuning

    enum Tuning {
        /// Blob radius from the design: a 64pt circle, one grid tile wide.
        static let radius: CGFloat = 32
        /// Stretch at which the blob splits (HO.md `blobMitosisThreshold`).
        static let splitDistance: CGFloat = 180
        /// Extra touch radius around a blob that still grabs it.
        static let grabSlop: CGFloat = 20

        /// How quickly the held lobe chases the finger (1/s)…
        static let lobeFollowRate: CGFloat = 16
        /// …and how much slower it gets as the stretch lengthens (viscosity).
        static let stretchResistance: CGFloat = 1.5

        /// Spring + damping pulling a released lobe back in (underdamped boing).
        static let stretchSpring: CGFloat = 160
        static let stretchDamping: CGFloat = 9

        /// Drift velocity retained per 60fps frame.
        static let driftDamping: CGFloat = 0.86
        /// Speed each daughter recoils away from the split (pt/s).
        static let splitRecoilSpeed: CGFloat = 140
        /// Jiggle given to each daughter along the split axis (pt/s).
        static let splitWobbleSpeed: CGFloat = 260
        /// Blobs merge once they're closer than this × the sum of their radii.
        static let mergeOverlap: CGFloat = 0.9

        /// Spring pulling a free blob onto the centre of its nearest tile (1/s²).
        static let tileSnapSpring: CGFloat = 60

        /// Tilt and shake: blobs flow like a thick liquid. Tilting pushes them
        /// "downhill" (pt/s² per g of tilt change); shaking throws them the
        /// opposite way to the phone's movement (pt/s² per g).
        static let tiltStrength: CGFloat = 2600
        static let shakeStrength: CGFloat = 2200
        /// How quickly a held angle becomes the new "level" (s), so blobs
        /// only flow while the phone is being tilted, not while held at an angle.
        static let levelAdaptTime: TimeInterval = 0.8
        /// Motion push below this (pt/s²) is ignored as hand jitter.
        static let motionDeadZone: CGFloat = 90
        /// Push at which the tile snap lets go completely (pt/s²).
        static let motionSnapRelease: CGFloat = 500
        /// How much a moving blob trails into a teardrop as it's pushed.
        static let motionSquish: CGFloat = 0.03

        /// Fraction of speed kept when bouncing off a screen edge.
        static let wallRestitution: CGFloat = 0.6
        /// Minimum impact speed (pt/s) for a wall bounce to tick.
        static let wallTickMinSpeed: CGFloat = 140

        /// Mitosis / merge pop (HO.md §3.5 sensory blueprint).
        static let popIntensity = 0.9
        static let popSharpness = 0.2

        /// Pull rumble strength at first touch and right before the split.
        static let stretchMinIntensity = 0.15
        static let stretchMaxIntensity = 0.85
        /// Base sharpness of the pull rumble (soft and viscous).
        static let stretchBaseSharpness = 0.2
    }

    // MARK: - Published State

    @Published var blobs: [BlobEntity] = []
    @Published private(set) var dragBlobID: UUID?
    /// True while a blob is held or anything is still moving; the view uses
    /// it to keep the menu hidden until every blob has settled.
    @Published private(set) var isMoving = false
    /// True while a blob sits on one of the six tiles around the menu button;
    /// the menu stays hidden until they're clear.
    @Published private(set) var isMenuZoneOccupied = false
    /// Tiles around the menu button, in canvas coordinates.
    private(set) var menuZone: CGRect?

    var isDragging: Bool { dragBlobID != nil }

    /// Nothing held, nothing moving, no rumble still decaying.
    var isSettled: Bool {
        !isDragging && settleEnergy == 0 && motionPush == .zero && blobs.allSatisfy(\.isAtRest)
    }

    // MARK: - Private

    private let drivesDisplayLink: Bool
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var isActive = false
    /// Tile grid the blobs settle into and stay within.
    private(set) var grid = BlobGrid()
    private var hasGrid: Bool { grid.canvasSize.width > 0 && grid.canvasSize.height > 0 }

    private var fingerPosition: CGPoint = .zero
    /// Finger position relative to the held blob's lobe at grab time.
    private var grabOffset: CGVector = .zero
    /// Set when a split/merge ends the grab; no new grab until the finger lifts.
    private var touchConsumed = false
    /// Decaying "boing" envelope for the rumble after a release.
    private var settleEnergy: CGFloat = 0
    /// Slowly-tracked gravity: the phone's "level" for tilt purposes.
    private var level: CGVector?
    /// Current push from tilting/shaking the phone (pt/s², screen axes).
    private(set) var motionPush: CGVector = .zero

    /// - Parameter drivesDisplayLink: pass `false` to drive `step(dt:)` manually (tests).
    init(drivesDisplayLink: Bool = true) {
        self.drivesDisplayLink = drivesDisplayLink
    }

    // MARK: - View Lifecycle

    func activate(in size: CGSize) {
        isActive = true
        grid.canvasSize = size
        if blobs.isEmpty {
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            blobs = [BlobEntity(center: hasGrid ? grid.nearestTileCenter(to: middle) : middle)]
        }
    }

    func updateCanvasSize(_ size: CGSize) {
        grid.canvasSize = size
        startDisplayLink()          // re-contain blobs inside the new bounds
    }

    /// The light and dark grids sit a point apart; resettle into the new one.
    func updateGridOrigin(_ origin: CGPoint) {
        guard grid.origin != origin else { return }
        grid.origin = origin
        startDisplayLink()
    }

    func deactivate() {
        isActive = false
        dragBlobID = nil
        touchConsumed = false
        settleEnergy = 0
        level = nil
        motionPush = .zero
        stopDisplayLink()
        HapticsManager.shared.stopContinuousFeedback()
    }

    // MARK: - Touch Entry Points

    /// Called for every touch move. Grabs a blob as soon as the finger is on
    /// one, so touching down beside a blob and sliding onto it also works.
    func touchChanged(to location: CGPoint) {
        fingerPosition = location
        guard !isDragging, !touchConsumed,
              let index = indexOfBlob(at: location) else { return }
        beginGrab(of: index, at: location)
        refreshIsMoving()
    }

    func touchEnded() {
        touchConsumed = false
        guard let index = draggedIndex else { return }
        dragBlobID = nil
        // Let the rumble "boing" out with the visible spring-back.
        let tension = blobs[index].stretchLength / Tuning.splitDistance
        settleEnergy = 0.2 + 0.5 * min(tension, 1)
        startDisplayLink()
        refreshIsMoving()
    }

    private func beginGrab(of index: Int, at location: CGPoint) {
        let blob = blobs[index]
        dragBlobID = blob.id
        grabOffset = CGVector(dx: location.x - blob.lobe.x, dy: location.y - blob.lobe.y)
        settleEnergy = 0
        startDisplayLink()

        // Contact tick: soft and dull — "I've got it".
        HapticsManager.shared.playClick(intensity: 0.4, sharpness: 0.25)
        let feel = Self.stretchHaptic(tension: 0)
        HapticsManager.shared.startScalableContinuousFeedback(initialLevel: feel.intensity,
                                                              sharpness: Tuning.stretchBaseSharpness)
    }

    // MARK: - Simulation

    /// Advance the simulation by one frame. The display link calls it on
    /// device; tests call it directly to drive the physics deterministically.
    func step(dt: CFTimeInterval) {
        let dtf = CGFloat(dt)
        let driftDamp = pow(Tuning.driftDamping, dtf * 60)

        for i in blobs.indices {
            let isDragged = blobs[i].id == dragBlobID
            if isDragged {
                stepDragged(&blobs[i], dt: dtf)
            } else {
                stepFree(&blobs[i], dt: dtf, driftDamp: driftDamp)
            }
            containWithinWalls(&blobs[i], isDragged: isDragged)
        }

        if let index = draggedIndex {
            let stretch = blobs[index].stretchLength
            driveStretchHaptics(tension: Double(min(stretch / Tuning.splitDistance, 1)))
            if stretch >= Tuning.splitDistance { split(at: index) }
        } else {
            settleStep(dt: dt)
        }

        mergeTouchingBlobs()
        refreshIsMoving()
    }

    private func refreshIsMoving() {
        let moving = !isSettled
        if moving != isMoving { isMoving = moving }
        let occupied = menuZone.map { zone in blobs.contains { zone.contains($0.center) } } ?? false
        if occupied != isMenuZoneOccupied { isMenuZoneOccupied = occupied }
    }

    /// Feed device motion (screen axes, in g). Tilting the phone, measured
    /// against a slowly-adapting level, and shaking it push the free blobs.
    func updateMotion(gravity: CGVector, userAcceleration: CGVector, interval: TimeInterval) {
        guard isActive else { return }
        var base = level ?? gravity
        let follow = CGFloat(1 - exp(-interval / Tuning.levelAdaptTime))
        base = base + (gravity - base).scaled(follow)
        level = base

        let tilt = (gravity - base).scaled(Tuning.tiltStrength)
        let shake = userAcceleration.scaled(-Tuning.shakeStrength)   // inertia: blobs lag the phone
        let push = tilt + shake
        let newPush = push.length < Tuning.motionDeadZone ? .zero : push
        guard newPush != motionPush else { return }
        motionPush = newPush
        if motionPush != .zero { startDisplayLink() }
    }

    /// Where the menu button sits, in canvas coordinates.
    func updateMenuAnchor(_ anchor: CGPoint) {
        menuZone = hasGrid ? grid.menuZone(around: anchor) : nil
        refreshIsMoving()
    }

    /// The held lobe chases the finger through viscous resistance that grows
    /// with the stretch, while the anchored end stays put. The lobe isn't kept
    /// on screen, so a pull to any edge can still reach the split distance.
    private func stepDragged(_ blob: inout BlobEntity, dt: CGFloat) {
        let target = CGPoint(x: fingerPosition.x - grabOffset.dx,
                             y: fingerPosition.y - grabOffset.dy)
        let oldStretch = blob.stretch

        let t = blob.stretchLength / Tuning.splitDistance
        let rate = Tuning.lobeFollowRate / (1 + Tuning.stretchResistance * t * t)
        let follow = 1 - exp(-rate * dt)
        var lobe = blob.lobe
        lobe.x += (target.x - lobe.x) * follow
        lobe.y += (target.y - lobe.y) * follow

        let stretch = CGVector(dx: lobe.x - blob.center.x, dy: lobe.y - blob.center.y)
        blob.stretch = stretch
        blob.stretchVelocity = (stretch - oldStretch).scaled(1 / dt)
        blob.velocity = .zero
    }

    /// Free blobs drift to rest and spring any stretch back in, keeping the
    /// peanut's midpoint fixed so both ends pull together like real goo.
    private func stepFree(_ blob: inout BlobEntity, dt: CGFloat, driftDamp: CGFloat) {
        if motionPush != .zero {
            // Pushed by tilting/shaking: the tile snap eases off as the push
            // grows, and heavy damping keeps the flow slow and syrupy.
            let snap = max(0, 1 - motionPush.length / Tuning.motionSnapRelease)
            var accel = motionPush
            if hasGrid && snap > 0 {
                let target = grid.nearestTileCenter(to: blob.center)
                accel = accel + CGVector(dx: target.x - blob.center.x,
                                         dy: target.y - blob.center.y).scaled(Tuning.tileSnapSpring * snap)
            }
            blob.velocity = (blob.velocity + accel.scaled(dt)).scaled(driftDamp)
            blob.center = blob.center.offset(by: blob.velocity.scaled(dt))
            // The body lags behind the push, so it stretches into a teardrop.
            blob.stretchVelocity = blob.stretchVelocity + motionPush.scaled(-Tuning.motionSquish * dt * 60)
        } else if hasGrid {
            // Drift while being drawn onto the centre of the nearest tile.
            let target = grid.nearestTileCenter(to: blob.center)
            let offset = CGVector(dx: target.x - blob.center.x, dy: target.y - blob.center.y)
            if offset.length < 0.5 && blob.velocity.length < 0.5 {
                blob.center = target
                blob.velocity = .zero
            } else {
                blob.velocity = (blob.velocity + offset.scaled(Tuning.tileSnapSpring * dt)).scaled(driftDamp)
                blob.center = blob.center.offset(by: blob.velocity.scaled(dt))
            }
        } else if blob.velocity.length > 0.5 {
            blob.velocity = blob.velocity.scaled(driftDamp)
            blob.center = blob.center.offset(by: blob.velocity.scaled(dt))
        } else {
            blob.velocity = .zero
        }

        let accel = blob.stretch.scaled(-Tuning.stretchSpring)
                  - blob.stretchVelocity.scaled(Tuning.stretchDamping)
        blob.stretchVelocity = blob.stretchVelocity + accel.scaled(dt)
        var newStretch = blob.stretch + blob.stretchVelocity.scaled(dt)
        if newStretch.length < 0.3 && blob.stretchVelocity.length < 0.5 {
            newStretch = .zero
            blob.stretchVelocity = .zero
        }
        blob.center = blob.center.offset(by: (blob.stretch - newStretch).scaled(0.5))
        blob.stretch = newStretch
    }

    // MARK: - Mitosis & Merge

    /// Pop the held peanut into two blobs the same size as the original: one
    /// where the anchor was, one where the lobe was. The grab ends here.
    private func split(at index: Int) {
        let parent = blobs[index]
        let axis = parent.stretch.scaled(1 / parent.stretchLength)

        var first = BlobEntity(center: parent.center, radius: parent.radius)
        first.id = parent.id
        first.velocity = axis.scaled(-Tuning.splitRecoilSpeed)
        first.stretchVelocity = axis.scaled(Tuning.splitWobbleSpeed)

        var second = BlobEntity(center: parent.lobe, radius: parent.radius)
        second.velocity = axis.scaled(Tuning.splitRecoilSpeed)
        second.stretchVelocity = axis.scaled(-Tuning.splitWobbleSpeed)

        blobs[index] = first
        blobs.append(second)
        endGrabForThisTouch()
        playPop()
    }

    /// Two blobs that touch merge into one blob of the same size, which starts
    /// as a peanut spanning both and pulls itself round.
    private func mergeTouchingBlobs() {
        guard blobs.count > 1 else { return }
        for i in blobs.indices {
            for j in blobs.indices where j > i {
                let a = blobs[i], b = blobs[j]
                guard closestGap(a, b) < (a.radius + b.radius) * Tuning.mergeOverlap else { continue }

                var merged = a
                merged.stretch = CGVector(dx: b.center.x - a.center.x, dy: b.center.y - a.center.y)
                merged.stretchVelocity = .zero
                merged.velocity = (a.velocity + b.velocity).scaled(0.5)
                blobs[i] = merged
                blobs.remove(at: j)

                if a.id == dragBlobID || b.id == dragBlobID { endGrabForThisTouch() }
                playPop()
                return          // one merge per frame keeps indices valid
            }
        }
    }

    /// Smallest distance between either end of `a` and either end of `b`.
    private func closestGap(_ a: BlobEntity, _ b: BlobEntity) -> CGFloat {
        [a.center, a.lobe].flatMap { p in [b.center, b.lobe].map { distance(p, $0) } }.min() ?? .infinity
    }

    private func endGrabForThisTouch() {
        dragBlobID = nil
        touchConsumed = true
        settleEnergy = 0
        HapticsManager.shared.stopContinuousFeedback()
    }

    private func playPop() {
        HapticsManager.shared.playClick(intensity: Tuning.popIntensity,
                                        sharpness: Tuning.popSharpness)
        SoundManager.shared.playBlobPop()
    }

    // MARK: - Haptics

    /// Continuous viscous rumble felt while pulling: a light hum at first
    /// touch that grows stronger and tighter as the neck nears the split.
    /// Haptic only — no sound until the pop.
    static func stretchHaptic(tension: Double) -> (intensity: Double, sharpness: Double) {
        let t = min(max(tension, 0), 1)
        return (intensity: Tuning.stretchMinIntensity
                    + (Tuning.stretchMaxIntensity - Tuning.stretchMinIntensity) * pow(t, 1.4),
                sharpness: 0.3 * t)
    }

    private func driveStretchHaptics(tension: Double) {
        let feel = Self.stretchHaptic(tension: tension)
        HapticsManager.shared.updateContinuousFeedback(intensity: feel.intensity,
                                                       sharpness: feel.sharpness)
    }

    /// After release, decay the rumble in time with the spring-back.
    private func settleStep(dt: CFTimeInterval) {
        guard settleEnergy > 0 else { return }
        settleEnergy *= CGFloat(pow(0.90, dt * 60))
        if settleEnergy > 0.03 {
            let wobble = 0.5 + 0.5 * sin(CACurrentMediaTime() * 34)
            HapticsManager.shared.updateContinuousFeedback(
                intensity: Double(settleEnergy) * 0.3 * wobble, sharpness: 0.25)
        } else {
            settleEnergy = 0
            HapticsManager.shared.stopContinuousFeedback()
        }
    }

    // MARK: - Walls

    /// Keep a blob's body inside the tile grid. Free blobs bounce (and tick on a hard
    /// hit); the held blob just stops so it doesn't fight the finger.
    private func containWithinWalls(_ blob: inout BlobEntity, isDragged: Bool) {
        let clamped = clampedInsideGrid(blob.center, radius: blob.radius)
        var impact: CGFloat = 0

        if clamped.x != blob.center.x {
            if (clamped.x - blob.center.x) * blob.velocity.dx < 0 {
                impact = max(impact, abs(blob.velocity.dx))
                blob.velocity.dx = isDragged ? 0 : -blob.velocity.dx * Tuning.wallRestitution
            }
            blob.center.x = clamped.x
        }
        if clamped.y != blob.center.y {
            if (clamped.y - blob.center.y) * blob.velocity.dy < 0 {
                impact = max(impact, abs(blob.velocity.dy))
                blob.velocity.dy = isDragged ? 0 : -blob.velocity.dy * Tuning.wallRestitution
            }
            blob.center.y = clamped.y
        }

        if !isDragged && impact > Tuning.wallTickMinSpeed {
            HapticsManager.shared.playClick(intensity: min(Double(impact) / 900, 0.5),
                                            sharpness: 0.3)
        }
    }

    /// Clamp a blob centre so the whole circle stays within the outer edges
    /// of the visible tiles. Only the held lobe may reach past them.
    private func clampedInsideGrid(_ p: CGPoint, radius r: CGFloat) -> CGPoint {
        guard hasGrid else { return p }
        let area = grid.bounds
        func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            lo + r <= hi - r ? min(max(v, lo + r), hi - r) : (lo + hi) / 2
        }
        return CGPoint(x: clamp(p.x, area.minX, area.maxX), y: clamp(p.y, area.minY, area.maxY))
    }

    // MARK: - Display Link

    private func startDisplayLink() {
        guard drivesDisplayLink, displayLink == nil else { return }
        lastTimestamp = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(displayLinkFired))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func displayLinkFired(_ link: CADisplayLink) {
        var dt = link.timestamp - lastTimestamp
        if dt <= 0 || dt > 0.1 { dt = 1.0 / 60.0 }
        lastTimestamp = link.timestamp
        step(dt: dt)
        // Go idle once nothing is moving — no reason to run at 120Hz at rest.
        if !isActive || isSettled { stopDisplayLink() }
    }

    // MARK: - Helpers

    private var draggedIndex: Int? {
        guard let id = dragBlobID else { return nil }
        return blobs.firstIndex { $0.id == id }
    }

    /// The blob whose body (either end of a peanut) is nearest the touch,
    /// within its radius plus `grabSlop`.
    private func indexOfBlob(at point: CGPoint) -> Int? {
        func reach(_ blob: BlobEntity) -> CGFloat {
            min(distance(blob.center, point), distance(blob.lobe, point))
        }
        return blobs.indices
            .filter { reach(blobs[$0]) <= blobs[$0].radius + Tuning.grabSlop }
            .min { reach(blobs[$0]) < reach(blobs[$1]) }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}

// MARK: - Vector Helpers

private extension CGPoint {
    func offset(by v: CGVector) -> CGPoint { CGPoint(x: x + v.dx, y: y + v.dy) }
}

private extension CGVector {
    var length: CGFloat { hypot(dx, dy) }
    func scaled(_ k: CGFloat) -> CGVector { CGVector(dx: dx * k, dy: dy * k) }
    static func + (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx + b.dx, dy: a.dy + b.dy) }
    static func - (a: CGVector, b: CGVector) -> CGVector { CGVector(dx: a.dx - b.dx, dy: a.dy - b.dy) }
}
