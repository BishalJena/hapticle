import SwiftUI

struct MagnetView: View {
    @StateObject private var model = MagnetModel()
    var onInteractionChange: ((Bool) -> Void)? = nil

    /// True while a drag that began too far from the puck is being ignored,
    /// so sweeping past the puck mid-gesture doesn't suddenly grab it.
    @State private var dragRejected = false

    private let ringOuterDiameter: CGFloat = 291   // 145.5 * 2, centre line of the raised ring
    private let ringInnerDiameter: CGFloat = 272   // 136 * 2, the recessed centre
    private let ringStrokeWidth: CGFloat = 19
    /// Touches within this distance of the puck center grab it (a bit past
    /// its edge, so it's thumb-friendly and forgiving mid-play).
    private let grabRadius: CGFloat = 56

    @Environment(IdleTracker.self) private var idleTracker

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.fidgetPrimary
                    .ignoresSafeArea()

                MagSafeRing(outerDiameter: ringOuterDiameter,
                            innerDiameter: ringInnerDiameter,
                            strokeWidth: ringStrokeWidth)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)

                MagnetPuck(isSeated: model.isOnRing, isPressed: model.isPressed)
                    .position(
                        x: geo.size.width / 2 + model.position.x,
                        y: geo.size.height / 2 + model.position.y
                    )
                    .allowsHitTesting(false) // the canvas-wide gesture below owns all touches
            }
            .contentShape(Rectangle()) // entire canvas receives touch events
            .gesture(dragGesture(in: geo))
            .onAppear { model.configure(canvasSize: geo.size) }
            .onChange(of: geo.size) { _, newSize in
                model.configure(canvasSize: newSize)
            }
        }
        // Keep the menu away until the puck has snapped home and stopped,
        // not just until the finger lifts.
        .onChange(of: model.isActive) { _, active in
            onInteractionChange?(active)
            if active {
                idleTracker.userInteracted()
            } else {
                idleTracker.restartTimer()
            }
        }
    }

    // MARK: - Drag Gesture

    /// Canvas-wide gesture: grabs the puck only if the touch begins within
    /// `grabRadius` of it, then tracks the finger in canvas coordinates.
    private func dragGesture(in geo: GeometryProxy) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if model.isDragging {
                    model.handleDragUpdated(to: value.location)
                } else if !dragRejected {
                    let puckCenter = CGPoint(
                        x: geo.size.width / 2 + model.position.x,
                        y: geo.size.height / 2 + model.position.y
                    )
                    let distance = hypot(value.startLocation.x - puckCenter.x,
                                         value.startLocation.y - puckCenter.y)
                    if distance <= grabRadius {
                        model.handleDragStarted(at: value.startLocation)
                        model.handleDragUpdated(to: value.location)
                    } else {
                        dragRejected = true
                    }
                }
            }
            .onEnded { _ in
                dragRejected = false
                if model.isDragging {
                    model.handleDragEnded()
                }
            }
    }
}

// MARK: - MagSafe Ring

/// Neumorphic MagSafe ring: a raised outer ring around a recessed centre.
/// Drawn from the theme colours, so it works in light and dark mode.
struct MagSafeRing: View {
    let outerDiameter: CGFloat
    let innerDiameter: CGFloat
    let strokeWidth: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    /// The dark design is much subtler: a faint rim light, no glow.
    private var highlightStrength: Double { colorScheme == .dark ? 0.22 : 0.9 }
    private var shadowStrength: Double { colorScheme == .dark ? 0.7 : 0.8 }

    var body: some View {
        ZStack {
            // Recessed centre: shadow on the top-left inner edge, light on the bottom-right.
            Circle()
                .fill(Color.fidgetPrimary)
                .frame(width: innerDiameter, height: innerDiameter)
                .overlay(innerShadow)

            // Raised ring: lit from the top-left, casting down-right.
            Circle()
                .stroke(Color.fidgetPrimary, lineWidth: strokeWidth)
                .frame(width: outerDiameter, height: outerDiameter)
                .shadow(color: Color.shadow.opacity(shadowStrength), radius: 8, x: 6, y: 6)
                .shadow(color: Color.highlight.opacity(highlightStrength), radius: 8, x: -6, y: -6)
        }
    }

    private var innerShadow: some View {
        ZStack {
            Circle()
                .stroke(Color.shadow.opacity(0.4), lineWidth: 8)
                .blur(radius: 6)
                .offset(x: 4, y: 4)
            Circle()
                .stroke(Color.highlight.opacity(highlightStrength * 0.65), lineWidth: 8)
                .blur(radius: 6)
                .offset(x: -4, y: -4)
        }
        .frame(width: innerDiameter, height: innerDiameter)
        .clipShape(Circle())
    }
}

// MARK: - Magnet Puck

/// Round steel magnet with a hole through the middle, ringed in red.
/// The hole is truly see-through, so the ring and background show inside it.
struct MagnetPuck: View {
    static let diameter: CGFloat = 70
    /// Outer edge of the red ring around the hole.
    static let redRingDiameter: CGFloat = 36
    static let redRingWidth: CGFloat = 3.5
    /// The see-through hole, just inside the red ring.
    static var holeDiameter: CGFloat { redRingDiameter - redRingWidth * 2 }
    static let bevelWidth: CGFloat = 3

    var isSeated: Bool = true
    var isPressed: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            // Brushed-steel face: soft light sweeping around the disc.
            Circle()
                .fill(
                    AngularGradient(
                        colors: [steel(0.98), steel(0.80), steel(0.93), steel(1.0),
                                 steel(0.84), steel(0.96), steel(0.98)],
                        center: .center,
                        angle: .degrees(-45)
                    )
                )
                .overlay(
                    // Overall top-left light so the face reads as slightly domed.
                    Circle().fill(
                        LinearGradient(colors: [.white.opacity(0.35), .clear, .black.opacity(0.08)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                )

            // Chamfered edge: bright top-left, dark bottom-right.
            Circle()
                .strokeBorder(
                    LinearGradient(colors: [steel(0.88), steel(0.62), steel(0.30)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: Self.bevelWidth
                )
            Circle()
                .strokeBorder(Color.white.opacity(0.7), lineWidth: 0.75)
                .padding(Self.bevelWidth)

            // Red ring around the hole.
            Circle()
                .strokeBorder(Color.accent, lineWidth: Self.redRingWidth)
                .frame(width: Self.redRingDiameter, height: Self.redRingDiameter)
        }
        .frame(width: Self.diameter, height: Self.diameter)
        // Punch the hole all the way through.
        .mask(
            Circle()
                .frame(width: Self.diameter, height: Self.diameter)
                .overlay(
                    Circle()
                        .frame(width: Self.holeDiameter, height: Self.holeDiameter)
                        .blendMode(.destinationOut)
                )
                .compositingGroup()
        )
        .compositingGroup()
        .shadow(color: .black.opacity(shadowOpacity), radius: isSeated ? 5 : 10,
                x: isSeated ? 3 : 6, y: isSeated ? 4 : 8)
        // Lifted off the ring while free, settling back down when it seats.
        .scaleEffect(isPressed ? 0.95 : (isSeated ? 1.0 : 1.05))
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isPressed)
        .animation(.spring(response: 0.3, dampingFraction: 0.55), value: isSeated)
    }

    private var shadowOpacity: Double {
        let base = colorScheme == .dark ? 0.55 : 0.25
        return isSeated ? base : base * 0.75
    }

    private func steel(_ brightness: Double) -> Color {
        Color(red: brightness * 0.96, green: brightness * 0.97, blue: brightness)
    }
}

// MARK: - Previews

#Preview("Light") {
    MagnetView()
        .preferredColorScheme(.light)
        .environment(IdleTracker())
}

#Preview("Dark") {
    MagnetView()
        .preferredColorScheme(.dark)
        .environment(IdleTracker())
}

#Preview("Puck") {
    HStack(spacing: 40) {
        MagnetPuck().padding(30).background(Color(white: 0.89))
        MagnetPuck().padding(30).background(Color(white: 0.27))
    }
}
