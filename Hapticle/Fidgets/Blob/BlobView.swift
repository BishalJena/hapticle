import SwiftUI

struct BlobView: View {
    @StateObject private var model = BlobModel()
    @Environment(\.colorScheme) private var colorScheme
    /// Reports `true` while a blob is held or still moving, `false` once
    /// every blob has settled, so the menu can stay out of the way.
    var onInteractionChange: ((Bool) -> Void)? = nil
    /// Reports whether a blob rests on the tiles around the menu button,
    /// which keeps the menu away entirely.
    var onMenuZoneChange: ((Bool) -> Void)? = nil
    
    var body: some View {
        GeometryReader { geo in
            ZStack {
                // ── 1. Full-screen background ────────────────────────────────
                Color.fidgetPrimary
                    .ignoresSafeArea()
                
                // ── 2. Neumorphic tile grid ──────────────────────────────────
                BlobBackgroundGrid(grid: BlobGrid(canvasSize: geo.size,
                                                  origin: BlobGrid.origin(for: colorScheme)))
                    .allowsHitTesting(false)
                
                // ── 3. Blobs ─────────────────────────────────────────────────
                //  Flat accent fill, no shadow or rim, per the Figma design:
                //  a circle at rest, a peanut while stretched.
                ForEach(model.blobs) { blob in
                    BlobShape(center: blob.center,
                              lobe: blob.lobe,
                              radius: blob.radius,
                              splitDistance: BlobModel.Tuning.splitDistance)
                        .fill(Color.accent)
                }
            }
            .contentShape(Rectangle())     // entire canvas receives touch events
            .gesture(dragGesture)
            .onAppear {
                model.updateGridOrigin(BlobGrid.origin(for: colorScheme))
                model.activate(in: geo.size)
                model.updateMenuAnchor(menuAnchor(in: geo))
                MotionManager.shared.start { [weak model] gravity, acceleration, interval in
                    model?.updateMotion(gravity: gravity, userAcceleration: acceleration,
                                        interval: interval)
                }
            }
            .onChange(of: geo.size) { _, size in
                model.updateCanvasSize(size)
                model.updateMenuAnchor(menuAnchor(in: geo))
            }
            .onChange(of: colorScheme) { _, scheme in
                model.updateGridOrigin(BlobGrid.origin(for: scheme))
            }
            .onChange(of: model.isMoving) { _, moving in onInteractionChange?(moving) }
            .onChange(of: model.isMenuZoneOccupied) { _, occupied in onMenuZoneChange?(occupied) }
            .onDisappear {
                MotionManager.shared.stop()
                model.deactivate()
                onInteractionChange?(false)
                onMenuZoneChange?(false)
            }
        }
    }
    
    /// The menu button's centre in this view's coordinates. The menu is laid
    /// out full-screen (ignoring safe areas), `bottomInset` up from the bottom.
    private func menuAnchor(in geo: GeometryProxy) -> CGPoint {
        CGPoint(x: geo.size.width / 2,
                y: geo.size.height + geo.safeAreaInsets.bottom - RadialMenuConfig.bottomInset)
    }

    // MARK: - Drag Gesture
    
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                // The menu/idle state is handled by ContentView, which hears
                // every touch and `onInteractionChange`.
                model.touchChanged(to: value.location)
            }
            .onEnded { _ in
                model.touchEnded()
            }
    }
}

// MARK: - Neumorphic Background Grid

/// Renders the 5-column × n-row grid of neumorphic raised tiles that fills
/// the blob canvas. Exact shadow values extracted from the Figma SVG assets.
///
/// Note: This view intentionally uses the SVG-template–friendly pattern —
/// tile fill = fidgetPrimary so `.foregroundStyle()` adapts the grid to any
/// theme automatically, with no separate SVG assets needed (per Moreno's note).
struct BlobBackgroundGrid: View {
    let grid: BlobGrid
    @Environment(\.colorScheme) private var colorScheme

    private var size: CGSize { grid.canvasSize }
    private var cols: Int { BlobGrid.columns }
    private var rows: Int { grid.drawnRows }
    private var tileSize: CGFloat { BlobGrid.tileSize }
    private var cornerRadius: CGFloat { BlobGrid.cornerRadius }
    
    // ── Shadow palette (from Figma filter nodes) ─────────────────────────────
    // Light: white highlight top-left, #A3B1C6 shadow bottom-right
    // Dark:  very subtle inversion, lower opacity on both channels.
    
    private var highlightColor: Color {
        colorScheme == .dark
        ? Color(white: 0.851).opacity(0.10)
        : Color.white
    }
    private var shadowColor: Color {
        colorScheme == .dark
        ? Color.black.opacity(0.15)
        : Color(red: 0.639, green: 0.694, blue: 0.776)
    }
    private var highlightX: CGFloat { colorScheme == .dark ? -5 : -3 }
    private var highlightY: CGFloat { colorScheme == .dark ? -5 : -3 }
    private var shadowX:    CGFloat { colorScheme == .dark ?  5 :  3 }
    private var shadowY:    CGFloat { colorScheme == .dark ?  5 :  3 }
    
    var body: some View {
        ZStack {
            ForEach(0..<rows, id: \.self) { row in
                ForEach(0..<cols, id: \.self) { col in
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(Color.fidgetPrimary)
                        .frame(width: tileSize, height: tileSize)
                        .shadow(color: highlightColor,
                                radius: 6,
                                x: highlightX, y: highlightY)
                        .shadow(color: shadowColor,
                                radius: 6,
                                x: shadowX, y: shadowY)
                        .position(grid.tileCenter(column: col, row: row))
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .opacity(0.5)
        .drawingGroup()     // flatten the grid to a single Metal texture — avoids
        // 60+ individual shadow composites on every frame.
    }
}

// MARK: - Previews

struct BlobView_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            BlobView()
                .preferredColorScheme(.light)
                .previewDisplayName("Blob — Light")
                .environment(IdleTracker())

            BlobView()
                .preferredColorScheme(.dark)
                .previewDisplayName("Blob — Dark")
                .environment(IdleTracker())

        }
    }
}
