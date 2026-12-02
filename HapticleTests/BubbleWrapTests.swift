import Testing
import Foundation
import CoreGraphics
import AVFoundation
import UIKit
import SwiftUI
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

    @Test func keepsTheMockProportionsOnA402ptScreen() {
        let grid = BubbleGrid(size: screen)
        // 7 gaps + 1 bubble span the 370pt between the 16pt margins.
        #expect(abs(grid.pitch / grid.diameter - 38.0 / 28.0) < 0.001)
        #expect(abs(grid.pitch * 7 + grid.diameter - 370) < 0.001)
        #expect(abs(grid.firstCenter.x - (16 + grid.radius)) < 0.001)
        let lastInRow = grid.center(of: BubbleGrid.columns - 1)
        #expect(abs(lastInRow.x - (402 - 16 - grid.radius)) < 0.001)
        #expect(grid.diameter > 34 && grid.diameter < 36)    // ~35pt bubbles
    }

    @Test func fillsTheScreenEightPerRow() {
        let grid = BubbleGrid(size: screen)
        #expect(BubbleGrid.columns == 8)
        let expectedRows = Int((760 - 32 - grid.diameter) / grid.pitch) + 1
        #expect(grid.rows == expectedRows)
        #expect(grid.rows >= 14)
        #expect(grid.count == grid.rows * 8)
        let top = grid.center(of: 0).y - grid.radius
        let bottom = grid.center(of: grid.count - 1).y + grid.radius
        #expect(top >= 0 && bottom <= screen.height)
        #expect(abs(top - (screen.height - bottom)) < 0.001) // centred vertically
    }

    @Test func scalesToNarrowerPhones() {
        let grid = BubbleGrid(size: CGSize(width: 375, height: 700))
        #expect(grid.diameter < BubbleGrid(size: screen).diameter)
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
        let target = 19                                      // row 2, column 3
        let c = grid.center(of: target)
        #expect(grid.index(at: c) == target)
        #expect(grid.index(at: CGPoint(x: c.x + grid.radius + 2, y: c.y)) == target)
    }

    @Test func gapsBetweenBubblesPopNothing() {
        let grid = BubbleGrid(size: screen)
        let a = grid.center(of: 0), b = grid.center(of: 9)
        let between = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        #expect(grid.index(at: between) == nil)
        #expect(grid.index(at: CGPoint(x: 2, y: 2)) == nil)
    }

    @Test func aFastSwipeCatchesEveryBubbleItCrosses() {
        let grid = BubbleGrid(size: screen)
        // One big jump across a whole row, as a quick flick might report.
        let path = grid.indices(from: grid.center(of: 40), to: grid.center(of: 47))
        #expect(path == Array(40...47))
    }

    @Test func refillRunsAsAWaveFromTheTopLeft() {
        let grid = BubbleGrid(size: screen)
        #expect(grid.refillDelay(for: 0) == 0)
        #expect(grid.refillDelay(for: 1) > 0)
        #expect(grid.refillDelay(for: 1) == grid.refillDelay(for: 8))   // same diagonal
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
        model.touchBegan(at: g.center(of: 16))
        model.touchMoved(to: g.center(of: 18))
        model.touchMoved(to: g.center(of: 23))
        model.touchEnded()
        #expect(model.popped == Set(16...23))
        // One pop per touch event, never one per bubble, so it can't buzz.
        #expect(feedback.pops == [1, 2, 5])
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
        model.touchMoved(to: model.grid.center(of: 7))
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

    @Test func herRecordingsAreBundledAndTrimmed() throws {
        for name in BubblePopPlayer.allResources {
            let url = try #require(Bundle.main.url(forResource: name, withExtension: "caf"), "\(name)")
            let file = try AVAudioFile(forReading: url)
            let seconds = Double(file.length) / file.processingFormat.sampleRate
            #expect(seconds > 0.05, "\(name)")
            // Singles are just the pop; bursts stay under ~half a second.
            let limit = BubblePopPlayer.singleResources.contains(name) ? 0.2 : 0.55
            #expect(seconds <= limit, "\(name)")
        }
    }

    @Test func clipsAreNormalisedWithoutClipping() throws {
        for name in BubblePopPlayer.allResources {
            let buffer = try #require(BubblePopPlayer.load(name), "\(name)")
            let samples = UnsafeBufferPointer(start: buffer.floatChannelData![0],
                                              count: Int(buffer.frameLength))
            let peak = samples.map { abs($0) }.max() ?? 0
            #expect(peak > 0.7 && peak < 0.95, "\(name) peak \(peak)")
            // Faded in and out, so no click at either end.
            #expect(abs(samples.first!) < 0.05 && abs(samples.last!) < 0.05, "\(name)")
        }
    }

    @Test func oneBubblePlaysASinglePop() {
        guard case .single = BubblePopPlayer.sound(forPopCount: 1) else {
            Issue.record("expected a single pop"); return
        }
        #expect(BubblePopPlayer.sound(forPopCount: 0) == nil)
    }

    @Test func severalAtOncePlayHerMultiPopRecordings() {
        #expect(BubblePopPlayer.sound(forPopCount: 2) == .shortBurst)
        #expect(BubblePopPlayer.sound(forPopCount: 3) == .shortBurst)
        #expect(BubblePopPlayer.sound(forPopCount: 4) == .longBurst)
        #expect(BubblePopPlayer.sound(forPopCount: 8) == .longBurst)
    }

    @Test func singlePopsNeverRepeatBackToBack() {
        let n = BubblePopPlayer.singleResources.count
        for previous in 0..<n {
            for r in 0..<(n - 1) {
                let v = BubblePopPlayer.nextVariant(previous: previous, random: { _ in r })
                #expect(v != previous)
                #expect((0..<n).contains(v))
            }
        }
        // Every other variant is reachable.
        let reachable = Set((0..<(n - 1)).map { r in BubblePopPlayer.nextVariant(previous: 0, random: { _ in r }) })
        #expect(reachable == Set(1..<n))
    }

    @Test func popPitchStaysWithinTheSpread() {
        let spread = BubblePopPlayer.pitchSpread
        #expect(abs(BubblePopPlayer.rate(random: 0.5) - 1) < 0.0001)
        #expect(abs(BubblePopPlayer.rate(random: 0) - pow(2, -spread / 1200)) < 0.0001)
        #expect(abs(BubblePopPlayer.rate(random: 1) - pow(2, spread / 1200)) < 0.0001)
        #expect(BubblePopPlayer.rate(random: -3) == BubblePopPlayer.rate(random: 0))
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

@MainActor
struct BubbleShadowTests {

    @Test func shadowsStayCrispNotHazy() {
        // Small blur and offset on a 28pt bubble keep the edges sharp.
        #expect(BubbleShadow.raisedBlur <= 2)
        #expect(BubbleShadow.poppedBlur <= 2)
        #expect(BubbleShadow.raisedOffset.width <= 2 && BubbleShadow.raisedOffset.height <= 2)
        #expect(BubbleShadow.poppedOffset <= 2)
    }

    @Test func darkModeHighlightDoesNotGlow() {
        #expect(BubbleShadow.highlightOpacity(.dark) <= 0.2)
        #expect(BubbleShadow.sheenOpacity(.dark) <= 0.1)
        #expect(BubbleShadow.highlightOpacity(.light) > BubbleShadow.highlightOpacity(.dark))
    }
}
