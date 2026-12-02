import Testing
import CoreGraphics
@testable import Hapticle

/// The tile grid blobs settle into (Figma: 5 × 66pt tiles on a 76pt pitch).
struct BlobGridTests {

    private let grid = BlobGrid(canvasSize: CGSize(width: 402, height: 874),
                                origin: CGPoint(x: 16, y: 15))

    @Test func tileCentresFollowTheFigmaPitch() {
        #expect(grid.tileCenter(column: 0, row: 0) == CGPoint(x: 49, y: 48))
        #expect(grid.tileCenter(column: 4, row: 1) == CGPoint(x: 353, y: 124))
    }

    @Test func onlyRowsFullyOnScreenCount() {
        // Rows start at y = 15, 91, …; row 10 would end at 15 + 760 + 66 = 841,
        // row 11 at 917, which is past the 874pt canvas.
        #expect(grid.fullRows == 11)
        #expect(grid.bounds.maxY <= 874)
        #expect(grid.drawnRows > grid.fullRows)         // the drawn grid still fills the screen
    }

    @Test func boundsSpanTheOuterEdgesOfTheTiles() {
        #expect(grid.bounds.minX == 16)
        #expect(grid.bounds.minY == 15)
        #expect(abs(grid.bounds.maxX - 386) < 0.001)     // 16 + 4 × 76 + 66
    }

    @Test func nearestTileSnapsAndClampsToTheGrid() {
        #expect(grid.nearestTileCenter(to: CGPoint(x: 60, y: 60)) == CGPoint(x: 49, y: 48))
        #expect(grid.nearestTileCenter(to: CGPoint(x: 240, y: 470)) == CGPoint(x: 277, y: 504))
        #expect(grid.nearestTileCenter(to: CGPoint(x: -500, y: -500)) == CGPoint(x: 49, y: 48))
        #expect(grid.nearestTileCenter(to: CGPoint(x: 900, y: 2000))
                == grid.tileCenter(column: 4, row: grid.fullRows - 1))
    }

    @Test func aBlobFitsInsideATile() {
        #expect(BlobModel.Tuning.radius * 2 <= BlobGrid.tileSize)
    }

    // MARK: - Menu zone

    /// iPhone 17 Pro: the Blob canvas is 402 × 778 inside the safe area and
    /// the menu button sits at y = 778 + 34 − 96 = 716, on row 9, column 2.
    private let phoneGrid = BlobGrid(canvasSize: CGSize(width: 402, height: 778),
                                     origin: CGPoint(x: 16, y: 15))
    private let menuButton = CGPoint(x: 201, y: 716)

    @Test func menuZoneIsTheSixTilesAroundTheMenuButton() {
        let zone = phoneGrid.menuZone(around: menuButton)
        // Columns 1–3 of the bottom two rows (8 and 9).
        let inside = [(1, 8), (2, 8), (3, 8), (1, 9), (2, 9), (3, 9)]
        for (c, r) in inside {
            #expect(zone.contains(phoneGrid.tileCenter(column: c, row: r)))
        }
        let outside = [(0, 9), (4, 9), (0, 8), (4, 8), (2, 7), (1, 7), (3, 7)]
        for (c, r) in outside {
            #expect(!zone.contains(phoneGrid.tileCenter(column: c, row: r)))
        }
    }

    @Test func menuZoneStaysOnTheGridForAButtonPastTheLastRow() {
        let zone = phoneGrid.menuZone(around: CGPoint(x: 201, y: 2000))
        #expect(zone.maxY <= phoneGrid.bounds.maxY + 0.001)
        #expect(zone.width > BlobGrid.tileSize * 2.9)
        #expect(zone.height > BlobGrid.tileSize * 1.9)
    }
}
