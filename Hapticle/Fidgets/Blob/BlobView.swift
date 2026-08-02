import SwiftUI

struct BlobView: View {
    @StateObject private var model = BlobModel()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(IdleTracker.self) private var idleTracker
    
    var body: some View {
        GeometryReader { geo in
            ZStack {
                // ── 1. Full-screen background ────────────────────────────────
                Color.fidgetPrimary
                    .ignoresSafeArea()
                
                // ── 2. Neumorphic tile grid ──────────────────────────────────
                BlobBackgroundGrid(size: geo.size, colorScheme: colorScheme)
                    .allowsHitTesting(false)
                
                // ── 3. Soft-body jelly blobs ─────────────────────────────────
                //  Each blob is a Verlet ring simulated in BlobModel; the view
                //  just draws whatever perimeter the physics produces. The blobs
                //  are composited as metaballs so that nearby ones bulge toward
                //  each other, join through a thinning neck, and snap apart —
                //  the connector is emergent, not a separate drawn element.
                GooeyBlobRender(rings: model.blobs.map(\.ringPoints), size: geo.size)
            }
            .contentShape(Rectangle())     // entire canvas receives touch events
            .gesture(dragGesture)
            .onAppear { model.activate(in: geo.size) }
            .onDisappear { model.deactivate() }
        }
    }
    
    // MARK: - Drag Gesture
    
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                // 2. Trigger interaction on touch (dragging the jelly)
                idleTracker.userInteracted()
                
                // Guard against multi-touch hijack mid-drag.
                if !model.isDragging {
                    model.handleDragStart(at: value.startLocation)
                } else {
                    model.handleDragChanged(to: value.location)
                }
            }
            .onEnded { _ in
                // 3. Restart AFK timer on release, even while jelly is still jiggling
                idleTracker.restartTimer()
                model.handleDragEnd()
            }
    }
}

// MARK: - Gooey Blob Render

/// Draws every blob into one metaball field so they behave like a single body of
/// liquid: nearby blobs bulge toward each other, join through a thinning neck,
/// and snap apart as they separate.
///
/// The trick is a blur followed by an alpha threshold. Blurring spreads each
/// blob's alpha into a soft falloff; where two falloffs overlap the summed alpha
/// clears the threshold and the two silhouettes resolve as one connected shape.
/// Nothing is drawn between the blobs — the neck is emergent, which is why it
/// thins and breaks on its own as they part.
///
/// Previously each blob was rendered independently, so two of them sat as
/// separate circles right up until the merge threshold fired and they popped
/// into one.
private struct GooeyBlobRender: View {
    let rings: [[CGPoint]]
    let size: CGSize

    /// How far the field reaches — i.e. how far apart blobs start bulging toward
    /// each other. Must stay in step with `BlobModel`'s merge distances so the
    /// logical merge lands on the frame the neck visually snaps.
    private let fieldReach: CGFloat = 14
    /// Alpha cutoff for the body. Lower = thicker, longer-lived necks.
    private let bodyThreshold = 0.42
    /// A higher cutoff yields a slightly shrunken silhouette; the difference
    /// between the two is the rim band.
    private let rimThreshold = 0.60

    var body: some View {
        field(threshold: bodyThreshold, color: .accent)
            // Top-left highlight → lower-right shadow gives the mass weight.
            // Applied to the fused silhouette rather than per blob, so a merged
            // pair casts one shadow instead of two overlapping ones.
            .shadow(color: Color.white.opacity(0.28), radius: 4, x: -2, y: -2)
            .shadow(color: Color(red: 0.537, green: 0.141, blue: 0.141).opacity(0.50),
                    radius: 7, x: 3, y: 4)
            // Soft glossy rim — a faint bright edge that catches the light and
            // sells the wet surface as the outline flexes. Built by punching the
            // shrunken silhouette out of the full one, so it traces the fused
            // outline (including the necks) instead of each blob separately.
            .overlay {
                field(threshold: bodyThreshold, color: .white)
                    .overlay {
                        field(threshold: rimThreshold, color: .black)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .opacity(0.22)
                    .blur(radius: 1.5)
                    .blendMode(.plusLighter)
            }
            .allowsHitTesting(false)
    }

    /// One pass of the metaball field at a given alpha cutoff.
    private func field(threshold: Double, color: Color) -> some View {
        Canvas { context, _ in
            // Filters apply to later-drawn content in reverse order of addition:
            // the blur runs first, then the threshold resolves the blurred field
            // into a hard-edged silhouette.
            context.addFilter(.alphaThreshold(min: threshold, color: color))
            context.addFilter(.blur(radius: fieldReach))
            context.drawLayer { layer in
                for ring in rings {
                    layer.fill(JellyBlobShape.catmullRomClosedPath(points: ring),
                               with: .color(.white))
                }
            }
        }
        .frame(width: size.width, height: size.height)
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
    let size: CGSize
    let colorScheme: ColorScheme
    
    // Grid geometry — mirrors the Figma SVG exactly.
    private let cols: Int = 5
    private let tileSize: CGFloat = 66
    private let step: CGFloat = 76          // tile + 10pt gap
    private let cornerRadius: CGFloat = 15
    
    private var startX: CGFloat { colorScheme == .dark ? 17 : 16 }
    private var startY: CGFloat { colorScheme == .dark ? 17 : 15 }
    
    /// Compute enough rows to fill any iPhone screen height.
    private var rows: Int {
        Int(ceil((size.height - startY) / step)) + 2
    }
    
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
                        .position(
                            x: startX + CGFloat(col) * step + tileSize / 2,
                            y: startY + CGFloat(row) * step + tileSize / 2
                        )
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
