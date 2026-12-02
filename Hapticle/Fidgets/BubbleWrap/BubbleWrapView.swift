//
//  BubbleWrapView.swift
//  Hapticle
//
//  A full-screen sheet of raised red bubbles, 10 per row. Tap one or swipe
//  across several to pop them. A popped bubble goes flat and white with a
//  small red splash at the bottom right. Once every bubble is popped the
//  sheet re-inflates in a wave.
//

import SwiftUI

struct BubbleWrapView: View {
    /// True while the radial menu is open over this screen. The red sheet
    /// fades out so the menu sits on the plain primary background instead
    /// of a hazy red blur.
    var isCovered = false

    @StateObject private var model = BubbleWrapModel()
    @Environment(IdleTracker.self) private var idleTracker

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.fidgetPrimary
                    .ignoresSafeArea()

                BubbleSheet(grid: model.grid, popped: model.popped)
                    .allowsHitTesting(false)
                    .opacity(isCovered ? 0 : 1)
                    .animation(.easeOut(duration: isCovered ? 0.2 : 0.25), value: isCovered)
            }
            .contentShape(Rectangle())
            .gesture(popGesture)
            .onAppear { model.layout(in: geo.size) }
            .onChange(of: geo.size) { _, size in model.layout(in: size) }
            .accessibilityElement()
            .accessibilityLabel("Bubble wrap")
            .accessibilityValue("\(model.remaining) of \(model.grid.count) bubbles left")
        }
    }

    private var popGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                idleTracker.userInteracted()
                if model.isTouching {
                    model.touchMoved(to: value.location)
                } else {
                    model.touchBegan(at: value.startLocation)
                    model.touchMoved(to: value.location)
                }
            }
            .onEnded { _ in
                idleTracker.restartTimer()
                model.touchEnded()
            }
    }
}

// MARK: - Sheet

private struct BubbleSheet: View {
    let grid: BubbleGrid
    let popped: Set<Int>

    var body: some View {
        ZStack {
            ForEach(0..<grid.count, id: \.self) { index in
                BubbleCell(isPopped: popped.contains(index),
                           diameter: grid.diameter,
                           refillDelay: grid.refillDelay(for: index))
                    .position(grid.center(of: index))
            }
        }
        .frame(width: grid.size.width, height: grid.size.height)
    }
}

// MARK: - One bubble

/// Draws a single bubble and animates it between raised and popped.
private struct BubbleCell: View {
    let isPopped: Bool
    let diameter: CGFloat
    let refillDelay: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            PoppedBubble(diameter: diameter, showsSplash: isPopped)
                .opacity(isPopped ? 1 : 0)

            RaisedBubble(diameter: diameter)
                .scaleEffect(isPopped ? (reduceMotion ? 1 : 0.7) : 1)
                .opacity(isPopped ? 0 : 1)
        }
        .frame(width: diameter, height: diameter)
        .animation(animation, value: isPopped)
    }

    /// Popping is near-instant; re-inflating springs back in the wave.
    private var animation: Animation {
        isPopped
        ? .easeOut(duration: 0.12)
        : .spring(duration: 0.4, bounce: reduceMotion ? 0 : 0.35).delay(refillDelay)
    }
}

/// Crisp neumorphic shadow values, matched to the Figma reference: small
/// blur and offset so edges read sharp instead of hazy. Dark mode tones
/// the highlight right down so popped bubbles don't glow with a halo.
enum BubbleShadow {
    static let raisedBlur: CGFloat = 1.5
    static let raisedOffset = CGSize(width: 1, height: 2)
    static let poppedBlur: CGFloat = 1.5
    static let poppedOffset: CGFloat = 1.5

    static func raisedOpacity(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.55 : 0.6 }
    static func highlightOpacity(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.12 : 0.9 }
    static func poppedShadowOpacity(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.6 : 0.55 }
    static func sheenOpacity(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.08 : 0.3 }
}

/// The unpopped bubble: a raised red dome with a soft drop shadow and a
/// darker rim at the bottom right.
private struct RaisedBubble: View {
    let diameter: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Circle()
            .fill(Color.accent)
            .overlay {
                // Inner shading: lit from the top-left, darker rim bottom-right.
                Circle()
                    .strokeBorder(
                        LinearGradient(colors: [.clear, .clear, Color.accentShadow],
                                       startPoint: .topLeading,
                                       endPoint: .bottomTrailing),
                        lineWidth: diameter * 0.09
                    )
                    .blur(radius: diameter * 0.04)
                    .clipShape(Circle())
            }
            .frame(width: diameter, height: diameter)
            .shadow(color: Color.shadow.opacity(BubbleShadow.raisedOpacity(colorScheme)),
                    radius: BubbleShadow.raisedBlur,
                    x: BubbleShadow.raisedOffset.width, y: BubbleShadow.raisedOffset.height)
    }
}

/// The popped bubble: a flat, light neumorphic disc with a red splash.
private struct PoppedBubble: View {
    let diameter: CGFloat
    let showsSplash: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Circle()
            .fill(Color.fidgetPrimary)
            .overlay {
                // Faint sheen across the deflated plastic.
                Circle()
                    .fill(LinearGradient(
                        colors: [Color.highlight.opacity(BubbleShadow.sheenOpacity(colorScheme)), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing))
            }
            .frame(width: diameter, height: diameter)
            // Tight, low-blur neumorphic pair: light top-left, shadow bottom-right.
            .shadow(color: Color.highlight.opacity(BubbleShadow.highlightOpacity(colorScheme)),
                    radius: BubbleShadow.poppedBlur,
                    x: -BubbleShadow.poppedOffset, y: -BubbleShadow.poppedOffset)
            .shadow(color: Color.shadow.opacity(BubbleShadow.poppedShadowOpacity(colorScheme)),
                    radius: BubbleShadow.poppedBlur,
                    x: BubbleShadow.poppedOffset, y: BubbleShadow.poppedOffset)
            .overlay {
                Splash(diameter: diameter)
                    .scaleEffect(showsSplash || reduceMotion ? 1 : 0.3)
                    .animation(.spring(duration: 0.25, bounce: 0.4), value: showsSplash)
            }
    }
}

/// Two red droplets near the bottom right of a popped bubble.
private struct Splash: View {
    let diameter: CGFloat

    var body: some View {
        ZStack {
            droplet(width: 0.23, height: 0.18)
                .rotationEffect(.degrees(-35))
                .offset(x: diameter * 0.16, y: diameter * 0.19)
            droplet(width: 0.08, height: 0.11)
                .rotationEffect(.degrees(15))
                .offset(x: diameter * 0.27, y: diameter * 0.04)
        }
    }

    private func droplet(width: CGFloat, height: CGFloat) -> some View {
        Ellipse()
            .fill(Color.accent)
            .overlay {
                Ellipse()
                    .fill(LinearGradient(colors: [.white.opacity(0.25), .clear],
                                         startPoint: .topLeading,
                                         endPoint: .center))
            }
            .frame(width: diameter * width, height: diameter * height)
    }
}

// MARK: - Previews

#Preview("Bubble Wrap — Light") {
    BubbleWrapView()
        .preferredColorScheme(.light)
        .environment(IdleTracker())
}

#Preview("Bubble Wrap — Dark") {
    BubbleWrapView()
        .preferredColorScheme(.dark)
        .environment(IdleTracker())
}
