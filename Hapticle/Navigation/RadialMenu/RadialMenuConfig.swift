//
//  RadialMenuConfig.swift
//  Hapticle
//
//  All tunable constants for the radial fidget selector live here so the
//  whole feel of the menu can be dialed in from one place.
//

import CoreGraphics
import Foundation
import SwiftUI

enum FidgetID: Int, CaseIterable, Identifiable {
    case pen, dial, ticket, magnet, blob, bubbleWrap
    
    var id: Int { rawValue }
    
    /// Asset name shown inside the satellite.
    var assetName: String {
        switch self {
        case .pen: "Icon/Pen"
        case .dial: "Icon/Dial"
        case .ticket: "Icon/Ticket"
        case .magnet: "Icon/Magnet"
        case .blob: "Icon/Blob"
        case .bubbleWrap: "Icon/BubbleWrap"
        }
    }
    
    /// Display label.
    var label: String {
        switch self {
        case .pen: "Pen"
        case .dial: "Dial"
        case .ticket: "Ticket"
        case .magnet: "Magnet"
        case .blob: "Blob"
        case .bubbleWrap: "Bubble Wrap"
        }
    }
    
    /// Angle (degrees, standard math convention: 0° = right, CCW positive) at
    /// which this node sits on the dome. Evenly spaced across 180° (every 36°
    /// for six nodes), so every node lands above the home ring:
    /// Pen=180 (left) … Bubble Wrap=0 (right).
    var domeAngleDegrees: Double {
        let gaps = Double(FidgetID.allCases.count - 1)
        return 180 - Double(rawValue) * (180 / gaps)
    }
}

/// Layout, timing, motion, and haptic parameters. One source of truth for tuning.
enum RadialMenuConfig {
    
    // MARK: Layout
    /// Diameter of the resting/home ring button.
    static let ringDiameter: CGFloat = 64
    /// Diameter of each satellite node.
    static let satelliteDiameter: CGFloat = 64
    /// Diameter of charge indicator
    static let chargeIndicatorDiameter: CGFloat = 72
    /// Distance from ring center to each satellite center when fully bloomed.
    static let bloomRadius: CGFloat = 128
    /// How far above the bottom safe area the ring center sits.
    static let bottomInset: CGFloat = 96
    /// A drag point within this distance of a node's center counts as hovering it.
    static let hitRadius: CGFloat = 36
    /// Height of the bottom gradient scrim behind the menu — covers the ring
    /// (96pt up) plus the bloom reach (128 + 32pt satellite radius), with headroom.
    static let scrimHeight: CGFloat = 280
    /// Scrim dim at the very bottom edge; it eases out to clear at the top.
    static let scrimMaxOpacity: Double = 0.32
    
    // MARK: Timing
    /// Hold duration required to fully charge and open the menu.
    static let holdDuration: TimeInterval = 0.4
    /// Delay between each satellite launching, for the staggered fan.
    static let bloomStagger: TimeInterval = 0.03
    /// Number of accelerating "wind-up" ticks felt during the charge.
    static let chargeTickCount = 8
    
    // MARK: Motion (Apple-style springs: duration + subtle bounce)
    // Asymmetric by design — the deliberate open is lively; the exits snap.
    /// Fan opening: lively, small overshoot.
    static let openSpring = SpringParams(duration: 0.40, bounce: 0.24)
    /// Fan cancel/close: snappier, no bounce — the system responding.
    static let closeSpring = SpringParams(duration: 0.24, bounce: 0.0)
    /// Hover magnetize: quick pop that settles.
    static let hoverSpring = SpringParams(duration: 0.22, bounce: 0.30)
    /// Commit confirm flare (node grows into the screen).
    static let commitSpring = SpringParams(duration: 0.34, bounce: 0.18)
    /// Demo screen swap on commit.
    static let collapseSpring = SpringParams(duration: 0.32, bounce: 0.12)
    
    /// Satellites emerge from the dot at this scale (never from 0 — nothing
    /// appears from nothing; the dot is their spatial origin).
    static let satelliteStartScale: CGFloat = 0.5
    /// Scale applied to the satellite the finger is hovering (magnetize).
    static let hoverScale: CGFloat = 1.25
    /// Scale applied to non-hovered siblings while another is hovered (recede).
    static let siblingScale: CGFloat = 0.9
    /// Chosen node flares to this scale as it commits (hero into the screen).
    static let commitFlareScale: CGFloat = 1.6
    /// Fan swings open like a hand fan: peak tilt (deg) that settles to 0.
    static let fanSwingDegrees: Double = 14
    /// Outward drift (pt) of unchosen nodes as they fall away on commit.
    static let siblingFallDrift: CGFloat = 22
    /// How long the commit confirm plays before the menu resets.
    static let commitBeat: TimeInterval = 0.30
    
    // MARK: Idle breathing (subtle — a constantly-visible decorative motion)
    static let breathScale: CGFloat = 1.025
    static let breathPeriod: TimeInterval = 3.0
    
    // MARK: Haptic score  (intensity, sharpness) — see design spec §7
    static let hapticPress = HapticBeat(intensity: 0.4, sharpness: 0.5)
    static let hapticChargeTick = HapticBeat(intensity: 0.2, sharpness: 0.6)
    static let hapticBloom = HapticBeat(intensity: 0.7, sharpness: 0.7)
    static let hapticSatelliteLand = HapticBeat(intensity: 0.15, sharpness: 0.8)
    static let hapticHoverEnter = HapticBeat(intensity: 0.5, sharpness: 0.9)
    static let hapticHoverLeave = HapticBeat(intensity: 0.2, sharpness: 0.5)
    static let hapticCommit = HapticBeat(intensity: 1.0, sharpness: 0.7)
    static let hapticCancel = HapticBeat(intensity: 0.3, sharpness: 0.3)
}

/// A single haptic transient's parameters.
struct HapticBeat {
    let intensity: Float
    let sharpness: Float
}

/// Abstract interface for radial menu haptic clicks.
protocol HapticFeedback {
    func play(_ beat: HapticBeat)
}

/// Connects the radial menu to the production haptics engine.
struct HapticsAdapter: HapticFeedback {
    func play(_ beat: HapticBeat) {
        HapticsManager.shared.playClick(
            intensity: Double(beat.intensity),
            sharpness: Double(beat.sharpness)
        )
    }
}


/// Spring description convertible to a SwiftUI `Animation`. Uses Apple's
/// duration+bounce model (easier to reason about than stiffness/damping).
struct SpringParams {
    let duration: Double
    let bounce: Double
}

extension Animation {
    /// Convert our `SpringParams` into a SwiftUI spring (duration + bounce).
    static func spring(_ p: SpringParams) -> Animation {
        .spring(duration: p.duration, bounce: p.bounce)
    }
}

extension View {
    /// Applies a customizable inner shadow effect using an overlay and mask combination.
    func innerShadowShift<Mask: View>(
        mask maskView: Mask,
        color: Color,
        blur: CGFloat = 8,
        x: CGFloat = 0,
        y: CGFloat = 0
    ) -> some View {
        self.overlay(
            Rectangle()
                .fill(color)
                .mask(maskView)
                .blur(radius: blur)
                .offset(x: x, y: y)
                .mask(maskView)
        )
    }
}

