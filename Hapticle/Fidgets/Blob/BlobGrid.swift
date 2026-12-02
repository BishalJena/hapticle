import SwiftUI

/// Geometry of the Blob screen's neumorphic tile grid, shared by the view
/// that draws it and the model that settles blobs into it. Values mirror the
/// Figma SVG: a 5-column grid of 66pt tiles on a 76pt pitch.
struct BlobGrid: Equatable {
    static let columns = 5
    static let tileSize: CGFloat = 66
    static let step: CGFloat = 76            // tile + 10pt gap
    static let cornerRadius: CGFloat = 15

    /// Top-left corner of the first tile.
    var origin: CGPoint
    var canvasSize: CGSize

    init(canvasSize: CGSize = .zero, origin: CGPoint = BlobGrid.origin(for: .light)) {
        self.canvasSize = canvasSize
        self.origin = origin
    }

    /// The Figma light and dark grids sit a point apart.
    static func origin(for colorScheme: ColorScheme) -> CGPoint {
        colorScheme == .dark ? CGPoint(x: 17, y: 17) : CGPoint(x: 16, y: 15)
    }

    /// Rows drawn: enough to fill the screen with some overflow.
    var drawnRows: Int {
        max(Int(ceil((canvasSize.height - origin.y) / Self.step)) + 2, 1)
    }

    /// Rows whose tiles sit entirely on screen. Blobs only settle in these.
    var fullRows: Int {
        max(Int(floor((canvasSize.height - origin.y - Self.tileSize) / Self.step)) + 1, 1)
    }

    func tileCenter(column: Int, row: Int) -> CGPoint {
        CGPoint(x: origin.x + CGFloat(column) * Self.step + Self.tileSize / 2,
                y: origin.y + CGFloat(row) * Self.step + Self.tileSize / 2)
    }

    /// The area covered by the fully visible tiles, from the outer edge of
    /// the first tile to the outer edge of the last.
    var bounds: CGRect {
        let last = tileCenter(column: Self.columns - 1, row: fullRows - 1)
        return CGRect(x: origin.x, y: origin.y,
                      width: last.x + Self.tileSize / 2 - origin.x,
                      height: last.y + Self.tileSize / 2 - origin.y)
    }

    /// Center of the fully visible tile closest to `point`.
    func nearestTileCenter(to point: CGPoint) -> CGPoint {
        func index(_ v: CGFloat, _ start: CGFloat, _ count: Int) -> Int {
            let i = Int(((v - start - Self.tileSize / 2) / Self.step).rounded())
            return min(max(i, 0), count - 1)
        }
        return tileCenter(column: index(point.x, origin.x, Self.columns),
                          row: index(point.y, origin.y, fullRows))
    }
}
