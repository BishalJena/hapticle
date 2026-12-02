import Testing
import Foundation
import CoreGraphics
@testable import Hapticle

/// Records what the Magnet would play instead of driving real hardware.
final class RecordingMagnetFeedback: MagnetFeedback {
    var snaps: [Double] = []
    var breakaways = 0
    var wallHits = 0
    var pullStarts = 0
    var pullUpdates: [Double] = []
    var pullStops = 0

    func snapped(strength: Double) { snaps.append(strength) }
    func brokeAway() { breakaways += 1 }
    func hitWall(strength: Double) { wallHits += 1 }
    func startPull(intensity: Double, sharpness: Double) { pullStarts += 1 }
    func updatePull(intensity: Double, sharpness: Double) { pullUpdates.append(intensity) }
    func stopPull() { pullStops += 1 }
}

@MainActor
struct MagnetModelTests {
    static let canvas = CGSize(width: 402, height: 874)
    static let center = CGPoint(x: 201, y: 437)
    static let frame = 1.0 / 60.0

    private func makeModel() -> (MagnetModel, RecordingMagnetFeedback) {
        let feedback = RecordingMagnetFeedback()
        let model = MagnetModel(feedback: feedback, runsOwnClock: false)
        model.configure(canvasSize: Self.canvas)
        return (model, feedback)
    }

    private func distanceFromRing(_ model: MagnetModel) -> Double {
        abs(hypot(model.position.x, model.position.y) - model.ringRadius)
    }

    /// Grab the puck where it rests and drag the finger to `target` (canvas coordinates).
    private func drag(_ model: MagnetModel, to target: CGPoint, seconds: Double = 0.6) {
        let start = CGPoint(x: Self.center.x + model.position.x, y: Self.center.y + model.position.y)
        model.handleDragStarted(at: start)
        let frames = Int(seconds / Self.frame)
        for i in 1...frames {
            let t = Double(i) / Double(frames)
            model.handleDragUpdated(to: CGPoint(x: start.x + (target.x - start.x) * t,
                                                y: start.y + (target.y - start.y) * t))
            model.step(dt: Self.frame)
        }
    }

    /// Run until the puck is seated and still, or `limit` seconds pass. Returns elapsed seconds.
    @discardableResult
    private func settle(_ model: MagnetModel, limit: Double = 3) -> Double {
        var elapsed = 0.0
        while model.isActive, elapsed < limit {
            model.step(dt: Self.frame)
            elapsed += Self.frame
        }
        return elapsed
    }

    @Test func startsSeatedOnTheRingAtThreeOClock() {
        let (model, _) = makeModel()
        #expect(model.isOnRing)
        #expect(abs(model.position.x - model.ringRadius) < 0.001)
        #expect(abs(model.position.y) < 0.001)
    }

    @Test func restsOnTopOfTheRaisedMagSafeRing() {
        let (model, _) = makeModel()
        // The raised ring's band spans 136–155pt from the centre.
        #expect(model.ringRadius > 136 && model.ringRadius < 155)
    }

    @Test func draggedAwayPuckSnapsBackOntoTheRing() {
        let (model, feedback) = makeModel()
        drag(model, to: CGPoint(x: 360, y: 760))
        #expect(!model.isOnRing)
        #expect(feedback.breakaways == 1)

        model.handleDragEnded()
        settle(model)
        #expect(model.isOnRing)
        #expect(!model.isActive)
        #expect(distanceFromRing(model) < 0.5)
        #expect(feedback.snaps.count == 1)
    }

    @Test func snapBackIsQuick() {
        let (model, _) = makeModel()
        drag(model, to: CGPoint(x: 360, y: 760))
        model.handleDragEnded()

        var elapsed = 0.0
        while !model.isOnRing, elapsed < 2 {
            model.step(dt: Self.frame)
            elapsed += Self.frame
        }
        #expect(model.isOnRing)
        #expect(elapsed < 0.4)
    }

    @Test func snapsToTheNearestPointOnTheRing() {
        let (model, _) = makeModel()
        // Pull straight down below the ring, then let go.
        drag(model, to: CGPoint(x: Self.center.x, y: Self.center.y + 320), seconds: 1)
        model.handleDragEnded()
        settle(model)
        #expect(model.isOnRing)
        // Lands near 6 o'clock, not back at 3 o'clock.
        let angle = atan2(model.position.y, model.position.x) * 180 / .pi
        #expect(abs(angle - 90) < 25)
    }

    @Test func releasedInsideTheRingStillSnapsOntoIt() {
        let (model, _) = makeModel()
        drag(model, to: Self.center, seconds: 1)
        #expect(!model.isOnRing)
        model.handleDragEnded()
        settle(model)
        #expect(model.isOnRing)
        #expect(distanceFromRing(model) < 0.5)
    }

    @Test func seatedPuckSlidesAroundTheRing() {
        let (model, feedback) = makeModel()
        // Drag along the ring to 6 o'clock, staying close to the band.
        let start = CGPoint(x: Self.center.x + model.position.x, y: Self.center.y)
        model.handleDragStarted(at: start)
        for i in 1...60 {
            let a = Double(i) / 60 * .pi / 2
            model.handleDragUpdated(to: CGPoint(x: Self.center.x + cos(a) * model.ringRadius,
                                                y: Self.center.y + sin(a) * model.ringRadius))
            model.step(dt: Self.frame)
        }
        #expect(model.isOnRing)
        #expect(feedback.breakaways == 0)
        #expect(distanceFromRing(model) < 0.5)
        #expect(model.position.y > 100)
    }

    @Test func lightPullDoesNotUnseat() {
        let (model, feedback) = makeModel()
        // 30pt off the ring is below the 48pt breakaway stretch.
        drag(model, to: CGPoint(x: Self.center.x + model.ringRadius + 30, y: Self.center.y))
        #expect(model.isOnRing)
        #expect(feedback.breakaways == 0)
    }

    @Test func menuStaysAwayUntilThePuckHasSettled() {
        let (model, _) = makeModel()
        #expect(!model.isActive)
        drag(model, to: CGPoint(x: 360, y: 760))
        #expect(model.isActive)
        model.handleDragEnded()
        // Still flying home right after the finger lifts.
        model.step(dt: Self.frame)
        #expect(model.isActive)
        settle(model)
        #expect(!model.isActive)
    }

    @Test func pullRumbleRunsWhileDraggingAndStopsAfter() {
        let (model, feedback) = makeModel()
        drag(model, to: CGPoint(x: 360, y: 760))
        #expect(feedback.pullStarts == 1)
        #expect(!feedback.pullUpdates.isEmpty)
        model.handleDragEnded()
        settle(model)
        #expect(feedback.pullStops >= 1)
    }

    @Test func pullHapticBuildsSmoothlyWithTension() {
        let samples = stride(from: 0.0, through: 1.0, by: 0.1).map { MagnetModel.pullHaptic(tension: $0) }
        for (a, b) in zip(samples, samples.dropFirst()) {
            #expect(b.intensity > a.intensity)
            #expect(b.sharpness >= a.sharpness)
        }
        #expect(samples.first!.intensity >= 0.1)   // felt from the first touch
        #expect(samples.last!.intensity <= 1)
        #expect(MagnetModel.pullHaptic(tension: -2) == MagnetModel.pullHaptic(tension: 0))
        #expect(MagnetModel.pullHaptic(tension: 5) == MagnetModel.pullHaptic(tension: 1))
    }

    @Test func harderSnapsClackHarder() {
        let gentle = MagnetModel.snapStrength(impactSpeed: 0)
        let fast = MagnetModel.snapStrength(impactSpeed: 2000)
        #expect(gentle >= 0.5)        // even a gentle seat is a clear clack
        #expect(fast > gentle)
        #expect(MagnetModel.snapStrength(impactSpeed: 100_000) == 1)
    }

    @Test func magnetNoLongerBuzzes() throws {
        // The old drag played a hum oscillator plus random tick crackle.
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Hapticle/Fidgets/Magnet/MagnetModel.swift"), encoding: .utf8)
        #expect(!source.contains("Oscillator"))
        #expect(!source.contains("Double.random"))
    }
}
