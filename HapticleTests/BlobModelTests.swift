import Testing
import CoreGraphics
@testable import Hapticle

/// Behaviour tests for the Blob fidget's physics (HO.md §3.5). The model is
/// built without a display link and stepped manually at 120Hz.
@MainActor
struct BlobModelTests {

    private let canvas = CGSize(width: 402, height: 874)
    private var middle: CGPoint { CGPoint(x: canvas.width / 2, y: canvas.height / 2) }
    private let frame: Double = 1.0 / 120.0

    // MARK: - Helpers

    private func makeModel() -> BlobModel {
        let model = BlobModel(drivesDisplayLink: false)
        model.activate(in: canvas)
        return model
    }

    private func run(_ model: BlobModel, seconds: Double) {
        for _ in 0..<Int(seconds / frame) { model.step(dt: frame) }
    }

    /// Drag from `start` to `end` at `speed` pt/s, then hold for `hold` seconds.
    /// Does not lift the finger.
    private func drag(_ model: BlobModel, from start: CGPoint, to end: CGPoint,
                      speed: CGFloat, hold: Double = 1.0) {
        let length = hypot(end.x - start.x, end.y - start.y)
        let frames = max(Int(length / speed / CGFloat(frame)), 1)
        for i in 0...frames {
            let t = CGFloat(i) / CGFloat(frames)
            model.touchChanged(to: CGPoint(x: start.x + (end.x - start.x) * t,
                                           y: start.y + (end.y - start.y) * t))
            model.step(dt: frame)
        }
        for _ in 0..<Int(hold / frame) {
            model.touchChanged(to: end)
            model.step(dt: frame)
        }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    // MARK: - Resting state (design)

    @Test func startsWithOneDesignSizedBlobInTheMiddle() {
        let model = makeModel()
        #expect(model.blobs.count == 1)
        #expect(model.blobs[0].radius == 32)          // 64pt circle from Figma
        #expect(model.blobs[0].center == middle)
        #expect(model.blobs[0].stretchLength == 0)
        #expect(model.isSettled)
    }

    @Test func blobStaysARoundCircleWhenLeftAlone() {
        let model = makeModel()
        run(model, seconds: 3)
        #expect(model.blobs.count == 1)
        #expect(model.blobs[0].center == middle)
        #expect(model.blobs[0].stretchLength == 0)
    }

    // MARK: - Grabbing

    @Test func touchOnBlobGrabsIt() {
        let model = makeModel()
        model.touchChanged(to: middle)
        #expect(model.isDragging)
        #expect(model.dragBlobID == model.blobs[0].id)
    }

    @Test func touchFarFromBlobDoesNotGrab() {
        let model = makeModel()
        model.touchChanged(to: CGPoint(x: 20, y: 40))
        #expect(!model.isDragging)
    }

    @Test func touchingDownBesideBlobThenSlidingOntoItGrabsIt() {
        let model = makeModel()
        model.touchChanged(to: CGPoint(x: middle.x, y: middle.y + 200))
        #expect(!model.isDragging)
        model.touchChanged(to: middle)
        #expect(model.isDragging)
    }

    // MARK: - Stretching & mitosis

    @Test func shortPullStretchesIntoPeanutWithoutSplitting() {
        let model = makeModel()
        let end = CGPoint(x: middle.x + 90, y: middle.y - 90)   // ~127pt
        drag(model, from: middle, to: end, speed: 400)

        #expect(model.blobs.count == 1)
        #expect(model.blobs[0].stretchLength > 100)
        #expect(model.blobs[0].stretchLength < BlobModel.Tuning.splitDistance)
        #expect(model.blobs[0].center == middle)               // anchored end stays put
    }

    @Test func pullPastSplitDistanceMakesTwoEqualBlobs() {
        let model = makeModel()
        let end = CGPoint(x: middle.x + 150, y: middle.y - 150)  // ~212pt
        drag(model, from: middle, to: end, speed: 600)

        #expect(model.blobs.count == 2)
        #expect(model.blobs.allSatisfy { $0.radius == 32 })      // same size as the original
        #expect(!model.isDragging)                               // the split ends the grab
        #expect(distance(model.blobs[0].center, model.blobs[1].center)
                >= BlobModel.Tuning.splitDistance)
    }

    @Test func horizontalPullFromTheMiddleCanStillSplit() {
        let model = makeModel()
        drag(model, from: middle, to: CGPoint(x: canvas.width - 1, y: middle.y), speed: 600)
        #expect(model.blobs.count == 2)
    }

    @Test func daughtersRecoilApartAndSettleAsCircles() {
        let model = makeModel()
        drag(model, from: middle, to: CGPoint(x: middle.x, y: middle.y - 230), speed: 600)
        model.touchEnded()
        run(model, seconds: 4)

        #expect(model.blobs.count == 2)
        #expect(model.blobs.allSatisfy { $0.stretchLength == 0 })
        #expect(model.isSettled)
    }

    @Test func sameTouchCannotGrabAgainAfterASplit() {
        let model = makeModel()
        let end = CGPoint(x: middle.x, y: middle.y - 230)
        drag(model, from: middle, to: end, speed: 600)
        #expect(model.blobs.count == 2)

        // Finger still down, sitting on the new daughter: no chain-splitting.
        model.touchChanged(to: model.blobs[1].center)
        #expect(!model.isDragging)

        // After lifting, a fresh touch grabs again.
        model.touchEnded()
        model.touchChanged(to: model.blobs[1].center)
        #expect(model.isDragging)
    }

    @Test func releasingEarlySpringsBackToACircleHalfwayAlongThePull() {
        let model = makeModel()
        let end = CGPoint(x: middle.x, y: middle.y + 120)
        drag(model, from: middle, to: end, speed: 400)
        let lobe = model.blobs[0].lobe
        model.touchEnded()
        run(model, seconds: 3)

        #expect(model.blobs.count == 1)
        #expect(model.blobs[0].stretchLength == 0)
        // Peanut pulls in from both ends, so it settles at the old midpoint.
        let midpoint = CGPoint(x: (middle.x + lobe.x) / 2, y: (middle.y + lobe.y) / 2)
        #expect(distance(model.blobs[0].center, midpoint) < 1)
        #expect(model.isSettled)
    }

    @Test func keepsSplittingWithNoBlobCap() {
        let model = makeModel()
        let columns = 4
        // 16 blobs: more than the old cap of 12.
        model.blobs = (0..<16).map { i in
            BlobEntity(center: CGPoint(x: 50 + CGFloat(i % columns) * 100,
                                       y: 60 + CGFloat(i / columns) * 100))
        }
        let start = model.blobs.last!.center
        drag(model, from: start, to: CGPoint(x: start.x, y: start.y + 400), speed: 600)

        #expect(model.blobs.count == 17)
        #expect(!model.isDragging)
    }

    // MARK: - Merging

    @Test func touchingBlobsMergeIntoOneDesignSizedBlob() {
        let model = makeModel()
        model.blobs = [BlobEntity(center: CGPoint(x: 150, y: 400)),
                       BlobEntity(center: CGPoint(x: 200, y: 400))]   // 50pt apart, overlapping
        model.step(dt: frame)
        #expect(model.blobs.count == 1)
        #expect(model.blobs[0].radius == 32)

        run(model, seconds: 3)
        #expect(model.blobs[0].stretchLength == 0)
        #expect(distance(model.blobs[0].center, CGPoint(x: 175, y: 400)) < 1)
    }

    @Test func stretchingOntoAnotherBlobMergesThem() {
        let model = makeModel()
        let other = CGPoint(x: middle.x, y: middle.y - 150)
        model.blobs.append(BlobEntity(center: other))
        drag(model, from: middle, to: other, speed: 400)

        #expect(model.blobs.count == 1)
        #expect(!model.isDragging)
    }

    @Test func blobsFarApartDoNotMerge() {
        let model = makeModel()
        model.blobs = [BlobEntity(center: CGPoint(x: 80, y: 400)),
                       BlobEntity(center: CGPoint(x: 300, y: 400))]
        run(model, seconds: 1)
        #expect(model.blobs.count == 2)
    }

    // MARK: - Walls

    @Test func driftingBlobStaysOnScreen() {
        let model = makeModel()
        var blob = BlobEntity(center: CGPoint(x: 60, y: 400))
        blob.velocity = CGVector(dx: -2000, dy: 0)
        model.blobs = [blob]
        run(model, seconds: 2)

        let r = model.blobs[0].radius
        #expect(model.blobs[0].center.x >= r)
        #expect(model.blobs[0].center.x <= canvas.width - r)
    }
}
