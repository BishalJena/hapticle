import Testing
import Foundation
import CoreGraphics
import AVFoundation
import UIKit
@testable import Hapticle

/// Records pops and refills instead of tapping a phone.
final class RecordingBubbleFeedback: BubbleWrapFeedback {
    private(set) var pops: [Int] = []
    private(set) var refills = 0
    func pop(count: Int) { pops.append(count) }
    func refill() { refills += 1 }
}

/// Holds scheduled work so a test decides when time passes.
final class ManualScheduler {
    private(set) var pending: [(delay: TimeInterval, action: () -> Void)] = []
    func schedule(_ delay: TimeInterval, _ action: @escaping () -> Void) {
        pending.append((delay, action))
    }
    func runAll() {
        let work = pending
        pending.removeAll()
        work.forEach { $0.action() }
    }
}

/// iPhone 17 Pro-sized canvas (402pt wide), as in the Figma mock.
private let screen = CGSize(width: 402, height: 760)

@MainActor
struct BubbleGridTests {

    @Test func matchesTheFigmaMockOnA402ptScreen() {
        let grid = BubbleGrid(size: screen)
        #expect(abs(grid.diameter - 28) < 0.001)
        #expect(abs(grid.pitch - 38) < 0.001)
        #expect(abs(grid.firstCenter.x - 30) < 0.001)       // 16pt margin + radius
        let lastInRow = grid.center(of: BubbleGrid.columns - 1)
        #expect(abs(lastInRow.x - (402 - 30)) < 0.001)       // same margin on the right
    }

    @Test func fillsTheScreenTenPerRow() {
        let grid = BubbleGrid(size: screen)
        #expect(BubbleGrid.columns == 10)
        #expect(grid.rows == 19)                             // (760 - 32 - 28) / 38 + 1
        #expect(grid.count == 190)
        let top = grid.center(of: 0).y - grid.radius
        let bottom = grid.center(of: grid.count - 1).y + grid.radius
        #expect(top >= 0 && bottom <= screen.height)
        #expect(abs(top - (screen.height - bottom)) < 0.001) // centred vertically
    }

    @Test func scalesToNarrowerPhones() {
        let grid = BubbleGrid(size: CGSize(width: 375, height: 700))
        #expect(grid.diameter < 28)
        #expect(abs(grid.pitch / grid.diameter - 38.0 / 28.0) < 0.001)
        let last = grid.center(of: BubbleGrid.columns - 1)
        #expect(last.x + grid.radius <= 375)
    }

    @Test func emptyCanvasHasNoBubbles() {
        let grid = BubbleGrid(size: .zero)
        #expect(grid.count == 0)
        #expect(grid.index(at: .zero) == nil)
        #expect(grid.indices(from: .zero, to: CGPoint(x: 100, y: 100)).isEmpty)
    }

    @Test func findsTheBubbleUnderAFinger() {
        let grid = BubbleGrid(size: screen)
        let target = 23                                      // row 2, column 3
        let c = grid.center(of: target)
        #expect(grid.index(at: c) == target)
        #expect(grid.index(at: CGPoint(x: c.x + grid.radius + 2, y: c.y)) == target)
    }

    @Test func gapsBetweenBubblesPopNothing() {
        let grid = BubbleGrid(size: screen)
        let a = grid.center(of: 0), b = grid.center(of: 11)
        let between = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        #expect(grid.index(at: between) == nil)
        #expect(grid.index(at: CGPoint(x: 2, y: 2)) == nil)
    }

    @Test func aFastSwipeCatchesEveryBubbleItCrosses() {
        let grid = BubbleGrid(size: screen)
        // One big jump across a whole row, as a quick flick might report.
        let path = grid.indices(from: grid.center(of: 40), to: grid.center(of: 49))
        #expect(path == Array(40...49))
    }

    @Test func refillRunsAsAWaveFromTheTopLeft() {
        let grid = BubbleGrid(size: screen)
        #expect(grid.refillDelay(for: 0) == 0)
        #expect(grid.refillDelay(for: 1) > 0)
        #expect(grid.refillDelay(for: 1) == grid.refillDelay(for: 10))  // same diagonal
        #expect(grid.refillDelay(for: grid.count - 1) > grid.refillDelay(for: 1))
    }
}

@MainActor
struct BubbleWrapModelTests {

    private func makeModel() -> (BubbleWrapModel, RecordingBubbleFeedback, ManualScheduler) {
        let feedback = RecordingBubbleFeedback()
        let scheduler = ManualScheduler()
        let model = BubbleWrapModel(feedback: feedback, scheduler: scheduler.schedule)
        model.layout(in: screen)
        return (model, feedback, scheduler)
    }

    @Test func startsWithEveryBubbleRaised() {
        let (model, _, _) = makeModel()
        #expect(model.popped.isEmpty)
        #expect(model.remaining == model.grid.count)
    }

    @Test func tapPopsOneBubbleWithOneCrispPop() {
        let (model, feedback, _) = makeModel()
        model.touchBegan(at: model.grid.center(of: 5))
        model.touchEnded()
        #expect(model.popped == [5])
        #expect(feedback.pops == [1])
    }

    @Test func aPoppedBubbleStaysPoppedAndSilent() {
        let (model, feedback, _) = makeModel()
        let c = model.grid.center(of: 5)
        model.touchBegan(at: c); model.touchEnded()
        model.touchBegan(at: c); model.touchEnded()
        model.touchBegan(at: c)
        model.touchMoved(to: CGPoint(x: c.x + 1, y: c.y))
        #expect(model.popped == [5])
        #expect(feedback.pops == [1])
    }

    @Test func swipePopsEveryBubbleItPasses() {
        let (model, feedback, _) = makeModel()
        let g = model.grid
        model.touchBegan(at: g.center(of: 20))
        model.touchMoved(to: g.center(of: 22))
        model.touchMoved(to: g.center(of: 29))
        model.touchEnded()
        #expect(model.popped == Set(20...29))
        // One pop per touch event, never one per bubble, so it can't buzz.
        #expect(feedback.pops == [1, 2, 7])
    }

    @Test func touchingTheGapPopsNothing() {
        let (model, feedback, _) = makeModel()
        model.touchBegan(at: CGPoint(x: 2, y: 2))
        model.touchEnded()
        #expect(model.popped.isEmpty)
        #expect(feedback.pops.isEmpty)
    }

    @Test func refillsAfterTheLastBubblePops() {
        let (model, feedback, scheduler) = makeModel()
        let g = model.grid
        for row in 0..<g.rows {
            model.touchBegan(at: g.center(of: row * BubbleGrid.columns))
            model.touchMoved(to: g.center(of: row * BubbleGrid.columns + BubbleGrid.columns - 1))
            model.touchEnded()
        }
        #expect(model.remaining == 0)
        #expect(model.isRefillPending)
        #expect(scheduler.pending.count == 1)
        #expect(scheduler.pending.first?.delay == BubbleWrapConfig.refillDelay)
        #expect(feedback.refills == 0)

        scheduler.runAll()
        #expect(model.popped.isEmpty)
        #expect(model.refillCount == 1)
        #expect(feedback.refills == 1)
        #expect(!model.isRefillPending)
    }

    @Test func noRefillWhileBubblesRemain() {
        let (model, _, scheduler) = makeModel()
        model.touchBegan(at: model.grid.center(of: 0))
        model.touchMoved(to: model.grid.center(of: 9))
        model.touchEnded()
        #expect(scheduler.pending.isEmpty)
        #expect(model.refillCount == 0)
    }

    @Test func relayoutKeepsPopsWhenTheSizeIsUnchanged() {
        let (model, _, _) = makeModel()
        model.touchBegan(at: model.grid.center(of: 3)); model.touchEnded()
        model.layout(in: screen)
        #expect(model.popped == [3])
    }
}

@MainActor
struct BubblePopSoundTests {

    @Test func popSampleIsBundledAndShort() throws {
        let url = try #require(Bundle.main.url(forResource: BubblePopPlayer.resource,
                                               withExtension: "caf"))
        let file = try AVAudioFile(forReading: url)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        #expect(seconds > 0.05)
        #expect(seconds < 0.3)
    }

    @Test func popPitchStaysWithinTheSpread() {
        let spread = BubblePopPlayer.pitchSpread
        #expect(abs(BubblePopPlayer.rate(random: 0.5) - 1) < 0.0001)
        #expect(abs(BubblePopPlayer.rate(random: 0) - pow(2, -spread / 1200)) < 0.0001)
        #expect(abs(BubblePopPlayer.rate(random: 1) - pow(2, spread / 1200)) < 0.0001)
        #expect(BubblePopPlayer.rate(random: -3) == BubblePopPlayer.rate(random: 0))
        #expect(BubblePopPlayer.rate(random: 7) == BubblePopPlayer.rate(random: 1))
    }
}

@MainActor
struct BubbleWrapMenuTests {

    @Test func bubbleWrapIsTheSixthFidgetOnTheRight() {
        #expect(FidgetID.allCases.count == 6)
        #expect(FidgetID.allCases.last == .bubbleWrap)
        #expect(FidgetID.bubbleWrap.label == "Bubble Wrap")
        #expect(FidgetID.bubbleWrap.domeAngleDegrees == 0)
        #expect(FidgetID.pen.domeAngleDegrees == 180)
    }

    @Test func menuNodesAreEvenlySpacedAndDontOverlap() {
        let angles = FidgetID.allCases.map(\.domeAngleDegrees)
        for (a, b) in zip(angles, angles.dropFirst()) {
            #expect(abs((a - b) - 36) < 0.0001)
        }
        let model = RadialMenuModel()
        let a = model.offset(for: .blob), b = model.offset(for: .bubbleWrap)
        let gap = hypot(a.width - b.width, a.height - b.height)
        #expect(gap > RadialMenuConfig.hitRadius * 2)
        #expect(model.hoverTarget(at: CGPoint(x: b.width, y: b.height)) == .bubbleWrap)
    }

    @Test func menuIconIsInTheAssetCatalog() {
        #expect(UIImage(named: FidgetID.bubbleWrap.assetName) != nil)
    }
}
