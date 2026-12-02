import SwiftUI

struct DialView: View {
    @StateObject private var model = DialModel()
    var onInteractionChange: ((Bool) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

#if DEBUG
    @State private var showDebugPanel = false
#endif

    // MARK: Geometry (from the Mid-Fi Dial designs, 402pt-wide frame)

    private let canvasSize: CGFloat = 320
    private var center: CGPoint { CGPoint(x: canvasSize / 2, y: canvasSize / 2) }

    private var isDark: Bool { colorScheme == .dark }
    /// Raised outer ring (centre-line radius and band width).
    private var ringRadius: CGFloat { isDark ? 145.5 : 146.9 }
    private var ringWidth: CGFloat { isDark ? 19 : 16.3 }
    /// Sunken centre the dimple turns inside.
    private var wellRadius: CGFloat { isDark ? 136 : 130 }
    /// Distance of the dimple's centre from the dial's centre.
    private let dimpleOrbit: CGFloat = 97.7
    private let dimpleDiameter: CGFloat = 40

    var body: some View {
        ZStack {
            Color.fidgetPrimary
                .ignoresSafeArea()

            dial
                .frame(width: canvasSize, height: canvasSize)

#if DEBUG
            // Invisible on purpose: tap the top-right corner to open the tuning panel (debug builds only).
            Button(action: {
                withAnimation(.spring(duration: 0.32, bounce: 0.12)) {
                    showDebugPanel.toggle()
                }
            }) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 20, weight: .bold))
                    .padding(12)
                    .background(Circle().fill(.thinMaterial))
                    .opacity(0.0)
            }
            .padding(.trailing, 24)
            .padding(.top, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

            if showDebugPanel {
                DialTuningPanel(tuning: $model.tuning) {
                    withAnimation(.spring(duration: 0.32, bounce: 0.12)) {
                        showDebugPanel = false
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
#endif
        }
        .onChange(of: model.isActive) { _, active in
            // Keeps the menu hidden until the dial has finished coasting and settled.
            onInteractionChange?(active)
        }
    }

    // MARK: - Dial

    private var dial: some View {
        ZStack {
            // 1. Raised outer ring (static, so the light always comes from the top-left).
            Circle()
                .stroke(Color.fidgetPrimary, lineWidth: ringWidth)
                .frame(width: ringRadius * 2, height: ringRadius * 2)
                .shadow(color: Color.shadow.opacity(model.isDragging ? 0.6 : 0.8),
                        radius: model.isDragging ? 4 : 5,
                        x: model.isDragging ? 4 : 5, y: model.isDragging ? 4 : 5)
                .shadow(color: Color.highlight.opacity(isDark ? 0.15 : (model.isDragging ? 0.7 : 0.9)),
                        radius: model.isDragging ? 4 : 5,
                        x: model.isDragging ? -4 : -5, y: model.isDragging ? -4 : -5)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: model.isDragging)

            // 2. Fixed tick scale, with the big tick at about 7:30 marking home.
            ForEach(0..<DialModel.detentCount, id: \.self) { index in
                tick(isHome: index == DialModel.homeTickIndex)
                    .rotationEffect(.degrees(Double(index) * 15))
            }
            .shadow(color: .black.opacity(isDark ? 0.35 : 0.2), radius: 1, x: 1, y: 2)

            // 3. Sunken centre.
            Circle()
                .fill(Color.fidgetPrimary)
                .frame(width: wellRadius * 2, height: wellRadius * 2)
                .dialInnerShadow(Circle(), color: Color.shadow.opacity(isDark ? 0.9 : 0.55),
                                 lineWidth: 14, blur: 8, x: 7, y: 7)
                .dialInnerShadow(Circle(), color: Color.highlight.opacity(isDark ? 0.12 : 1),
                                 lineWidth: 14, blur: 7, x: -7, y: -7)

            // 4. Red finger dimple: the only part that moves. Positioned by trig rather
            //    than rotated, so its hollow shading stays lit from the top-left.
            dimple
                .offset(dimpleOffset)
        }
        .frame(width: canvasSize, height: canvasSize)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if !model.isDragging {
                        model.handleDragStarted(at: value.startLocation, dialCenter: center)
                    }
                    model.handleDragUpdated(to: value.location, dialCenter: center)
                }
                .onEnded { value in
                    model.handleDragEnded(velocity: value.velocity, touchPoint: value.location, dialCenter: center)
                }
        )
        .accessibilityElement()
        .accessibilityLabel(Text("Dial"))
        .accessibilityValue(Text("Notch \(positiveNotch)"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.nudge(by: 1)
            case .decrement: model.nudge(by: -1)
            @unknown default: break
            }
        }
    }

    private var positiveNotch: Int {
        let n = DialModel.detentCount
        return ((DialModel.detentIndex(for: model.rotationAngle) % n) + n) % n
    }

    private var dimpleOffset: CGSize {
        // Clockwise from 12 o'clock, screen y pointing down.
        let angle = DialModel.homeTickDegrees * .pi / 180 + model.rotationAngle
        return CGSize(width: dimpleOrbit * sin(angle), height: -dimpleOrbit * cos(angle))
    }

    private func tick(isHome: Bool) -> some View {
        let width: CGFloat = isHome ? 4 : 3
        let length: CGFloat = isHome ? 18 : 12
        // Outer end at 155pt from the centre, like the design.
        let centreRadius = 155 - length / 2
        return Capsule()
            .fill(tickFill)
            .frame(width: width, height: length)
            .offset(y: -centreRadius)
    }

    private var tickFill: LinearGradient {
        if isDark {
            let tone = Color(white: 0.8)
            return LinearGradient(colors: [tone, tone], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(
            colors: [Color(red: 210 / 255, green: 213 / 255, blue: 218 / 255),
                     Color(red: 148 / 255, green: 152 / 255, blue: 160 / 255)],
            startPoint: .top, endPoint: .bottom)
    }

    /// A shallow hollow in the dial face, like the finger dimple on a hardware knob:
    /// shadow on the upper-left inner wall, light catching the lower-right wall.
    private var dimple: some View {
        Circle()
            .fill(Color.accent)
            .frame(width: dimpleDiameter, height: dimpleDiameter)
            .overlay(
                // Bowl: slightly darker towards the upper-left, where the light can't reach.
                Circle().fill(RadialGradient(colors: [.black.opacity(0.18), .clear],
                                             center: UnitPoint(x: 0.38, y: 0.38),
                                             startRadius: 0, endRadius: dimpleDiameter * 0.6))
            )
            .dialInnerShadow(Circle(), color: .black.opacity(0.55), lineWidth: 6, blur: 3, x: 3, y: 3)
            .dialInnerShadow(Circle(), color: .white.opacity(isDark ? 0.25 : 0.4), lineWidth: 4, blur: 2.5, x: -2, y: -2)
            // Rim: the surrounding surface's edge catches light on the lower-right.
            .overlay(
                Circle()
                    .strokeBorder(
                        LinearGradient(colors: [.black.opacity(0.25), Color.highlight.opacity(isDark ? 0.2 : 0.8)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1)
            )
    }
}

// MARK: - Inner shadow helper

private extension View {
    /// Inner shadow for a neumorphic hollow: a blurred stroke shifted by (x, y) and
    /// clipped to the shape. A positive offset darkens the upper-left inside edge.
    func dialInnerShadow<S: Shape>(_ shape: S, color: Color, lineWidth: CGFloat, blur: CGFloat,
                                   x: CGFloat, y: CGFloat) -> some View {
        overlay(
            shape
                .stroke(color, lineWidth: lineWidth)
                .blur(radius: blur)
                .offset(x: x, y: y)
                .mask(shape)
        )
    }
}

#if DEBUG
// MARK: - Debug tuning panel

/// Live sliders for the Dial's feel, so it can be tuned on a real phone.
/// Debug builds only; "Copy Settings" puts the values on the clipboard.
struct DialTuningPanel: View {
    @Binding var tuning: DialTuning
    var onClose: () -> Void

    var body: some View {
        VStack {
            Spacer()

            VStack(spacing: 20) {
                HStack {
                    Text("Dial Feel")
                        .font(.system(.headline, design: .rounded))
                        .fontWeight(.bold)
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                            .font(.title2)
                    }
                }

                ScrollView {
                    VStack(spacing: 16) {
                        TuningSlider(title: "Coast friction (lower = longer spin)", value: $tuning.coastFriction, range: 0.5...10, format: "%.2f")
                        TuningSlider(title: "Notch stickiness", value: $tuning.notchStickiness, range: 0...0.9, format: "%.2f")
                        TuningSlider(title: "Click strength", value: $tuning.clickIntensity, range: 0...1, format: "%.2f")
                        TuningSlider(title: "Click sharpness", value: $tuning.clickSharpness, range: 0...1, format: "%.2f")
                        TuningSlider(title: "Big-tick thunk strength", value: $tuning.homeIntensity, range: 0...1, format: "%.2f")
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 280)

                Divider()

                HStack(spacing: 16) {
                    Button(action: {
                        UIPasteboard.general.string = """
                        Dial Settings:
                        Coast friction: \(String(format: "%.2f", tuning.coastFriction))
                        Notch stickiness: \(String(format: "%.2f", tuning.notchStickiness))
                        Click strength: \(String(format: "%.2f", tuning.clickIntensity))
                        Click sharpness: \(String(format: "%.2f", tuning.clickSharpness))
                        Big-tick thunk: \(String(format: "%.2f", tuning.homeIntensity))
                        """
                    }) {
                        Label("Copy Settings", systemImage: "doc.on.doc.fill")
                            .font(.system(.subheadline, design: .rounded))
                            .fontWeight(.bold)
                            .foregroundColor(.white)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity)
                            .background(Color.accent)
                            .cornerRadius(12)
                    }

                    Button(action: { tuning = .standard }) {
                        Text("Defaults")
                            .font(.system(.subheadline, design: .rounded))
                            .fontWeight(.bold)
                            .foregroundColor(.primary)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity)
                            .background(Color.secondary.opacity(0.15))
                            .cornerRadius(12)
                    }
                }
            }
            .padding(24)
            .background(.thinMaterial)
            .cornerRadius(28)
            .shadow(color: Color.black.opacity(0.12), radius: 16, x: 0, y: 10)
            .padding(.horizontal, 24)
            .padding(.bottom, 60)
        }
    }
}

struct TuningSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(.caption, design: .rounded))
                    .foregroundColor(.secondary)
                Spacer()
                Text(String(format: format, value))
                    .font(.system(.caption, design: .monospaced))
                    .fontWeight(.bold)
            }
            Slider(value: $value, in: range)
        }
    }
}
#endif

// MARK: - Previews

#Preview("Light") {
    DialView()
        .preferredColorScheme(.light)
}

#Preview("Dark") {
    DialView()
        .preferredColorScheme(.dark)
}
