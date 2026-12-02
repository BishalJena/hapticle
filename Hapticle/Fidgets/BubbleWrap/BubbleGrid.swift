//
//  BubbleGrid.swift
//  Hapticle
//
//  Pure layout for the Bubble Wrap sheet: where each bubble sits, which
//  bubble a finger is over, and which bubbles a swipe passes through.
//  No SwiftUI state lives here, so it is easy to test.
//

import CoreGraphics

struct BubbleGrid: Equatable {
    /// Bubbles per row (Beatrice's call: 8, bigger than the 10 in the mock).
    static let columns = 8
    /// The Figma mock's proportions: a bubble is 28/38 of its pitch, and the
    /// sheet sits 16pt from each edge. Bubble size follows from the width.
    static let designDiameter: CGFloat = 28
    static let designPitch: CGFloat = 38
    static let designMargin: CGFloat = 16
    /// Extra reach around each bubble so a quick finger doesn't miss it.
    static let touchSlack: CGFloat = 4

    let size: CGSize
    let diameter: CGFloat
    let pitch: CGFloat
    let rows: Int
    /// Centre of the top-left bubble.
    let firstCenter: CGPoint

    init(size: CGSize) {
        self.size = size
        let margin = Self.designMargin
        let designWidth = Self.designPitch * CGFloat(Self.columns - 1) + Self.designDiameter
        let scale = max(0, size.width - 2 * margin) / designWidth
        diameter = Self.designDiameter * scale
        pitch = Self.designPitch * scale

        let usableHeight = size.height - 2 * margin - diameter
        rows = (pitch > 0 && usableHeight >= 0) ? Int(usableHeight / pitch) + 1 : 0

        // Centre the sheet so the leftover space is shared top and bottom.
        let sheetHeight = rows > 0 ? CGFloat(rows - 1) * pitch + diameter : 0
        let top = (size.height - sheetHeight) / 2
        firstCenter = CGPoint(x: margin + diameter / 2, y: top + diameter / 2)
    }

    var count: Int { rows * Self.columns }
    var radius: CGFloat { diameter / 2 }

    func row(of index: Int) -> Int { index / Self.columns }
    func column(of index: Int) -> Int { index % Self.columns }

    func center(of index: Int) -> CGPoint {
        CGPoint(x: firstCenter.x + CGFloat(column(of: index)) * pitch,
                y: firstCenter.y + CGFloat(row(of: index)) * pitch)
    }

    /// The bubble under `point`, if the point is on (or just beside) one.
    func index(at point: CGPoint) -> Int? {
        guard count > 0, pitch > 0 else { return nil }
        let col = Int(((point.x - firstCenter.x) / pitch).rounded())
        let row = Int(((point.y - firstCenter.y) / pitch).rounded())
        guard (0..<Self.columns).contains(col), (0..<rows).contains(row) else { return nil }
        let index = row * Self.columns + col
        let c = center(of: index)
        let reach = radius + Self.touchSlack
        let dx = point.x - c.x, dy = point.y - c.y
        return dx * dx + dy * dy <= reach * reach ? index : nil
    }

    /// Every bubble a finger passes over going from `start` to `end`, in the
    /// order it reaches them. Samples the path finely so a fast swipe that
    /// jumps between touch events still pops the bubbles in between.
    func indices(from start: CGPoint, to end: CGPoint) -> [Int] {
        guard count > 0 else { return [] }
        let dx = end.x - start.x, dy = end.y - start.y
        let length = (dx * dx + dy * dy).squareRoot()
        let stepLength = max(diameter / 4, 1)
        let steps = max(1, Int((length / stepLength).rounded(.up)))

        var seen = Set<Int>()
        var ordered: [Int] = []
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let p = CGPoint(x: start.x + dx * t, y: start.y + dy * t)
            if let index = index(at: p), seen.insert(index).inserted {
                ordered.append(index)
            }
        }
        return ordered
    }

    /// Delay before a bubble re-inflates during a refill, so the sheet fills
    /// back up in a diagonal wave from the top-left corner.
    func refillDelay(for index: Int) -> Double {
        Double(row(of: index) + column(of: index)) * BubbleWrapConfig.refillWaveStep
    }
}
