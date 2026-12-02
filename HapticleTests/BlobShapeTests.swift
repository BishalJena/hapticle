import Testing
import SwiftUI
@testable import Hapticle

/// Geometry tests for the Blob's flat circle / peanut outline.
@MainActor
struct BlobShapeTests {

    private let radius: CGFloat = 32
    private let split: CGFloat = 180
    private let canvas = CGRect(x: 0, y: 0, width: 402, height: 874)

    private func shape(center: CGPoint, lobe: CGPoint) -> Path {
        BlobShape(center: center, lobe: lobe, radius: radius, splitDistance: split)
            .path(in: canvas)
    }

    @Test func restingBlobIsA64ptCircle() {
        let c = CGPoint(x: 200, y: 400)
        let box = shape(center: c, lobe: c).boundingRect
        #expect(abs(box.width - 64) < 0.5)
        #expect(abs(box.height - 64) < 0.5)
        #expect(abs(box.midX - c.x) < 0.5)
        #expect(abs(box.midY - c.y) < 0.5)
    }

    @Test func peanutSpansBothEnds() {
        let c = CGPoint(x: 200, y: 400)
        let lobe = CGPoint(x: 300, y: 400)
        let path = shape(center: c, lobe: lobe)
        let box = path.boundingRect
        #expect(abs(box.minX - (c.x - radius)) < 0.5)
        #expect(abs(box.maxX - (lobe.x + radius)) < 0.5)
        #expect(path.contains(CGPoint(x: 250, y: 400)))     // the neck is filled
    }

    @Test func neckThinsAsTheStretchGrows() {
        func neckHalfWidth(at d: CGFloat) -> CGFloat {
            let c = CGPoint(x: 100, y: 400)
            let path = shape(center: c, lobe: CGPoint(x: c.x + d, y: 400))
            let midX = c.x + d / 2
            var y: CGFloat = 0
            while path.contains(CGPoint(x: midX, y: 400 - y - 0.25)) { y += 0.25 }
            return y
        }
        let short = neckHalfWidth(at: 83)
        let long = neckHalfWidth(at: 175)
        #expect(short > 12)          // chubby peanut, like the design frame
        #expect(long < short / 2)    // visibly thinned just before the split
        #expect(long > 0)            // still connected
    }

    @Test func noNeckWhenCirclesCoincideOrArePastTheSplit() {
        let c = CGPoint(x: 100, y: 100)
        #expect(BlobShape.neckPath(from: c, to: c, radius: radius, splitDistance: split) == nil)
        #expect(BlobShape.neckPath(from: c, to: CGPoint(x: 100 + split + 1, y: 100),
                                   radius: radius, splitDistance: split) == nil)
        #expect(BlobShape.neckPath(from: c, to: CGPoint(x: 160, y: 100),
                                   radius: radius, splitDistance: split) != nil)
    }

    @Test func neckSpreadNarrowsTowardTheSplit() {
        let near = BlobShape.neckSpread(distance: 0, splitDistance: split)
        let far = BlobShape.neckSpread(distance: split, splitDistance: split)
        #expect(near > far)
        #expect(BlobShape.neckSpread(distance: split * 2, splitDistance: split) == far)
    }
}
