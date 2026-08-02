import SwiftUI
import CoreHaptics

class HapticsManager {
    static let shared = HapticsManager()

    /// Global strength multiplier for every haptic in the app — one dial instead
    /// of dozens of scattered literals. Tuned hot on purpose: the Taptic Engine
    /// draws negligible power next to the display, so there is nothing to save by
    /// running the fidgets timid.
    var hapticGain: Double = 1.0

    /// Above this shaped intensity a transient alone has hit the actuator's
    /// ceiling, so it gets a short continuous "body" underneath it (see
    /// `playClick`). Below it, a bare transient is the crisper choice.
    private let bodyThreshold: Double = 0.8
    private let bodyDuration: TimeInterval = 0.03

    private var engine: CHHapticEngine?
    private var continuousPlayer: CHHapticAdvancedPatternPlayer?
    private var isEngineSupported: Bool = false
    private var isEngineRunning: Bool = false

    // Throttling for transient clicks (prevent CoreHaptics 32Hz rate-limit warnings)
    private var lastClickTime: TimeInterval = 0
    private let minClickInterval: TimeInterval = 0.030 // 30ms gap (approx 33Hz max)
    /// Shaped intensity of the click that claimed the current throttle window, so
    /// a stronger event arriving inside it can preempt rather than be dropped.
    private var lastClickIntensity: Double = 0
    /// How much stronger a click must be to preempt one already inside the window.
    private let preemptMargin: Double = 0.25

    // Fallback generators for Simulators and non-CoreHaptics hardware
    private let impactLight = UIImpactFeedbackGenerator(style: .light)
    private let impactMedium = UIImpactFeedbackGenerator(style: .medium)
    private let impactHeavy = UIImpactFeedbackGenerator(style: .heavy)
    private let selectionFeedback = UISelectionFeedbackGenerator()
    
    init() {
        prepareEngine()
        impactLight.prepare()
        impactMedium.prepare()
        impactHeavy.prepare()
        selectionFeedback.prepare()
    }
    
    private func prepareEngine() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            isEngineSupported = false
            return
        }
        do {
            engine = try CHHapticEngine()
            try engine?.start()
            isEngineRunning = true
            isEngineSupported = true
            
            // Automatically restart the engine if it stops asynchronously
            engine?.stoppedHandler = { [weak self] reason in
                print("Haptic Engine Stopped: \(reason)")
                self?.isEngineRunning = false
            }
            engine?.resetHandler = { [weak self] in
                print("Haptic Engine Reset")
                try? self?.engine?.start()
                self?.isEngineRunning = true
            }
        } catch {
            print("Failed to initialize Haptic Engine: \(error)")
            isEngineSupported = false
            isEngineRunning = false
        }
    }
    
    /// Play a transient tick. `intensity` and `sharpness` are given in the
    /// natural 0…1 Core Haptics range and are clamped defensively — an
    /// out-of-range value used to throw out of `CHHapticPattern` and silently
    /// degrade the whole click to a blunt `UIImpactFeedbackGenerator`, which made
    /// any tuning above 1.0 a no-op.
    func playClick(intensity: Double, sharpness: Double) {
        let shaped = shapedIntensity(intensity)
        let shapedSharpness = sharpness.clampedToUnit

        let currentTime = CACurrentMediaTime()
        if currentTime - lastClickTime < minClickInterval {
            // Inside the rate-limit window. Dropping by arrival order alone lets a
            // faint crackle swallow the slot for a big clack that lands 5ms later,
            // so only a clearly stronger event is allowed to preempt.
            guard shaped > lastClickIntensity + preemptMargin else { return }
        }
        lastClickTime = currentTime
        lastClickIntensity = shaped

        if isEngineSupported, let engine = engine {
            // Ensure engine is running before starting the player (fixes error -4805)
            if !isEngineRunning {
                do {
                    try engine.start()
                    isEngineRunning = true
                } catch {
                    print("Failed to restart Haptic Engine: \(error)")
                    playFallbackClick(intensity: shaped)
                    return
                }
            }

            do {
                let intensityParam = CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(shaped))
                let sharpnessParam = CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(shapedSharpness))

                var events = [CHHapticEvent(eventType: .hapticTransient,
                                            parameters: [intensityParam, sharpnessParam],
                                            relativeTime: 0)]

                // Past the ceiling, amplitude has nothing left to give — a transient
                // is capped at 1.0. Duration does: a short continuous body under the
                // transient reads as a distinctly heavier thump than the transient
                // alone, and it is the only headroom left for the big hits.
                if shaped >= bodyThreshold {
                    let bodyAmount = (shaped - bodyThreshold) / (1 - bodyThreshold)
                    let bodyIntensity = CHHapticEventParameter(parameterID: .hapticIntensity,
                                                               value: Float(bodyAmount * 0.7))
                    // Duller than the strike: weight lives in the low end.
                    let bodySharpness = CHHapticEventParameter(parameterID: .hapticSharpness,
                                                               value: Float(shapedSharpness * 0.4))
                    events.append(CHHapticEvent(eventType: .hapticContinuous,
                                                parameters: [bodyIntensity, bodySharpness],
                                                relativeTime: 0,
                                                duration: bodyDuration))
                }

                let pattern = try CHHapticPattern(events: events, parameters: [])
                let player = try engine.makePlayer(with: pattern)
                try player.start(atTime: CHHapticTimeImmediate)
            } catch {
                print("Failed to play haptic click (i=\(shaped), s=\(shapedSharpness)): \(error)")
                playFallbackClick(intensity: shaped)
            }
        } else {
            playFallbackClick(intensity: shaped)
        }
    }

    private func playFallbackClick(intensity: Double) {
        if intensity > 0.7 {
            impactHeavy.impactOccurred()
        } else if intensity > 0.4 {
            impactMedium.impactOccurred()
        } else {
            selectionFeedback.selectionChanged()
        }
    }
    
    func startContinuousFeedback(intensity: Double, sharpness: Double) {
        guard isEngineSupported, let engine = engine else { return }
        
        // Ensure engine is running before starting continuous feedback
        if !isEngineRunning {
            do {
                try engine.start()
                isEngineRunning = true
            } catch {
                print("Failed to restart Haptic Engine for continuous feedback: \(error)")
                return
            }
        }
        
        do {
            if continuousPlayer != nil {
                updateContinuousFeedback(intensity: intensity, sharpness: sharpness)
                return
            }

            let intensityParam = CHHapticEventParameter(parameterID: .hapticIntensity,
                                                        value: Float(shapedIntensity(intensity)))
            let sharpnessParam = CHHapticEventParameter(parameterID: .hapticSharpness,
                                                        value: Float(sharpness.clampedToUnit))

            let event = CHHapticEvent(eventType: .hapticContinuous, parameters: [intensityParam, sharpnessParam], relativeTime: 0, duration: 100)
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            continuousPlayer = try engine.makeAdvancedPlayer(with: pattern)
            try continuousPlayer?.start(atTime: CHHapticTimeImmediate)
        } catch {
            print("Failed to start continuous feedback: \(error)")
        }
    }
    
    func updateContinuousFeedback(intensity: Double, sharpness: Double) {
        guard isEngineSupported, let player = continuousPlayer else { return }
        let intensity = shapedIntensity(intensity)
        let sharpness = sharpness.clampedToUnit
        do {
            let intensityParam = CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: Float(intensity), relativeTime: 0)
            let sharpnessParam = CHHapticDynamicParameter(parameterID: .hapticSharpnessControl, value: Float(sharpness), relativeTime: 0)
            try player.sendParameters([intensityParam, sharpnessParam], atTime: CHHapticTimeImmediate)
        } catch {
            print("Failed to update continuous haptics, invalidating player: \(error)")
            continuousPlayer = nil // Invalidate player so it is recreated on the next frame
        }
    }
    
    func stopContinuousFeedback() {
        guard isEngineSupported else { return }
        try? continuousPlayer?.stop(atTime: CHHapticTimeImmediate)
        continuousPlayer = nil
    }

    // MARK: - Strength Shaping

    /// Clamp to the Core Haptics contract, then apply the perceptual curve and
    /// the global gain.
    ///
    /// Felt strength is roughly logarithmic in amplitude, so a linear 0.5 reads
    /// far weaker than "half". `pow(i, 0.7)` lifts the mid-range — where most of
    /// the fidget palette actually lives — while leaving the 0 and 1 endpoints
    /// exactly where they were.
    private func shapedIntensity(_ intensity: Double) -> Double {
        let clamped = intensity.clampedToUnit
        guard clamped > 0 else { return 0 }
        return (pow(clamped, 0.7) * hapticGain).clampedToUnit
    }
}

private extension Double {
    /// Core Haptics intensity/sharpness must be within 0…1; clamp defensively
    /// so an out-of-range tuning value degrades gracefully instead of failing.
    var clampedToUnit: Double { Swift.max(0, Swift.min(1, self)) }
}
