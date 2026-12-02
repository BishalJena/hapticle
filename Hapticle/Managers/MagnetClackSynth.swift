import AVFoundation

/// Procedural "clack" of a steel puck snapping onto a magnet: a bright metallic
/// strike with a low body thump, followed by a smaller rebound strike a few
/// milliseconds later. Generated in code, so there is no sample to license.
final class MagnetClackSynth {

    /// Whole sound, both strikes included.
    static let duration: Float = 0.14
    /// Delay of the rebound strike after the first contact.
    static let reboundDelay: Float = 0.034
    /// Loudness of the rebound relative to the first strike.
    static let reboundLevel: Float = 0.4

    private var node: AVAudioSourceNode?
    private var elapsed: Float = .greatestFiniteMagnitude
    private var intensity: Float = 0

    /// One sample of the clack at time `t` (seconds since contact).
    /// `noise` is a white-noise value in -1…1 for the contact click.
    static func sample(at t: Float, intensity: Float, noise: Float) -> Float {
        guard t >= 0, t < duration else { return 0 }
        let s = strike(t, noise: noise) + reboundLevel * strike(t - reboundDelay, noise: noise)
        // Short fade at the very end so the tail never clicks off.
        let fadeStart = duration - 0.01
        let fade: Float = t > fadeStart ? (duration - t) / 0.01 : 1
        let value = s * 0.8 * max(0, min(intensity, 1)) * fade
        return max(-1, min(1, value))
    }

    private static func strike(_ t: Float, noise: Float) -> Float {
        guard t >= 0 else { return 0 }
        let twoPi = 2 * Float.pi
        let ring = 0.55 * sin(twoPi * 2300 * t) * exp(-95 * t)      // steel ring
        let partial = 0.3 * sin(twoPi * 3750 * t) * exp(-150 * t)   // inharmonic shimmer
        let thump = 0.5 * sin(twoPi * 160 * t) * exp(-55 * t)       // body of the hit
        let click = 0.45 * noise * exp(-1100 * t)                   // contact transient
        return ring + partial + thump + click
    }

    /// Attach the voice to `engine` the first time it's needed.
    func attachIfNeeded(to engine: AVAudioEngine, sampleRate: Double) {
        guard node == nil else { return }
        let dt = Float(1 / sampleRate)
        let source = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList in
            guard let self else { return noErr }
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            var t = self.elapsed
            let level = self.intensity
            for frame in 0..<Int(frameCount) {
                let value = t < Self.duration
                    ? Self.sample(at: t, intensity: level, noise: Float.random(in: -1...1))
                    : 0
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = value
                }
                if t < Self.duration { t += dt }
            }
            self.elapsed = t
            return noErr
        }
        engine.attach(source)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        engine.connect(source, to: engine.mainMixerNode, format: format)
        node = source
    }

    /// Restart the clack from the top at the given loudness (0…1).
    func trigger(intensity: Double) {
        self.intensity = Float(max(0, min(intensity, 1)))
        elapsed = 0
    }
}
