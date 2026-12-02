import Testing
import CoreGraphics
@testable import Hapticle

/// Tilting and shaking the phone makes the blobs flow like a thick liquid.
@MainActor
struct BlobMotionTests {

    private let canvas = CGSize(width: 402, height: 874)
    private var grid: BlobGrid { BlobGrid(canvasSize: canvas) }
    private let frame: Double = 1.0 / 60.0
    private let flat = CGVector(dx: 0, dy: 0)

    private func makeModel(with centers: [CGPoint]? = nil) -> BlobModel {
        let model = BlobModel(drivesDisplayLink: false)
        model.activate(in: canvas)
        if let centers { model.blobs = centers.map { BlobEntity(center: $0) } }
        return model
    }

    /// Feed one motion sample and advance one frame, for `seconds`.
    private func run(_ model: BlobModel, seconds: Double,
                     gravity: (Double) -> CGVector, shake: (Double) -> CGVector = { _ in .zero }) {
        var t = 0.0
        while t < seconds {
            model.updateMotion(gravity: gravity(t), userAcceleration: shake(t), interval: frame)
            model.step(dt: frame)
            t += frame
        }
    }

    private var middleTile: CGPoint { grid.tileCenter(column: 2, row: 5) }

    @Test func tiltingTheRightEdgeDownFlowsBlobsRight() {
        let model = makeModel(with: [middleTile])
        run(model, seconds: 0.1, gravity: { _ in flat })               // settle the level
        // Tip the phone ~35° to the right over half a second.
        run(model, seconds: 0.5, gravity: { t in CGVector(dx: 0.6 * min(t / 0.5, 1), dy: 0) })
        #expect(model.blobs[0].center.x > middleTile.x + 20)
        #expect(abs(model.blobs[0].center.y - middleTile.y) < 5)
    }

    @Test func flowIsSlowAndSyrupy() {
        let model = makeModel(with: [middleTile])
        run(model, seconds: 0.1, gravity: { _ in flat })
        var fastest: CGFloat = 0
        var t = 0.0
        while t < 0.6 {
            model.updateMotion(gravity: CGVector(dx: 0.6 * min(t / 0.3, 1), dy: 0),
                               userAcceleration: .zero, interval: frame)
            model.step(dt: frame)
            fastest = max(fastest, hypot(model.blobs[0].velocity.dx, model.blobs[0].velocity.dy))
            t += frame
        }
        #expect(fastest > 30)
        #expect(fastest < 400)          // a viscous ooze, not a skating puck
    }

    @Test func blobsLagBehindAShakeAndSquish() {
        let model = makeModel(with: [middleTile])
        // Jolt the phone to the right: the blob is left behind, moving left.
        run(model, seconds: 0.15, gravity: { _ in flat }, shake: { _ in CGVector(dx: 1.2, dy: 0) })
        #expect(model.blobs[0].velocity.dx < 0)
        #expect(model.blobs[0].stretchLength > 1)         // body trails into a teardrop
    }

    @Test func holdingTheNewAngleLetsBlobsSettleBackOntoTiles() {
        let model = makeModel(with: [middleTile, grid.tileCenter(column: 0, row: 1)])
        run(model, seconds: 0.1, gravity: { _ in flat })
        run(model, seconds: 6, gravity: { t in CGVector(dx: 0, dy: 0.7 * min(t / 0.4, 1)) })

        #expect(model.motionPush == .zero)                // the angle became the new level
        #expect(model.isSettled)
        #expect(model.blobs.allSatisfy { $0.center == grid.nearestTileCenter(to: $0.center) })
    }

    @Test func shakingHardNeverThrowsBlobsOffTheGrid() {
        let model = makeModel(with: [grid.tileCenter(column: 4, row: 0),
                                     grid.tileCenter(column: 0, row: grid.fullRows - 1)])
        run(model, seconds: 3, gravity: { _ in flat },
            shake: { t in CGVector(dx: 2.5 * sin(t * 25), dy: 2.5 * cos(t * 19)) })
        run(model, seconds: 5, gravity: { _ in flat })

        for blob in model.blobs {
            #expect(blob.center.x - blob.radius >= grid.bounds.minX - 0.01)
            #expect(blob.center.x + blob.radius <= grid.bounds.maxX + 0.01)
            #expect(blob.center.y - blob.radius >= grid.bounds.minY - 0.01)
            #expect(blob.center.y + blob.radius <= grid.bounds.maxY + 0.01)
            #expect(blob.center == grid.nearestTileCenter(to: blob.center))
        }
        #expect(model.isSettled)
    }

    @Test func handJitterDoesNotMoveBlobs() {
        let model = makeModel(with: [middleTile])
        run(model, seconds: 2, gravity: { t in CGVector(dx: 0.01 * sin(t * 30), dy: -0.7) },
            shake: { t in CGVector(dx: 0.02 * sin(t * 40), dy: 0.02 * cos(t * 35)) })
        #expect(model.blobs[0].center == middleTile)
        #expect(model.isSettled)
    }

    @Test func heldBlobIgnoresMotion() {
        let model = makeModel(with: [middleTile])
        model.touchChanged(to: middleTile)
        run(model, seconds: 0.5, gravity: { _ in flat }, shake: { _ in CGVector(dx: 1.5, dy: 0) })
        #expect(model.isDragging)
        #expect(model.blobs[0].center == middleTile)
    }
}
