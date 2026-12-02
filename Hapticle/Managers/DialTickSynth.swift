import AVFoundation

/// Procedural notch sounds for the Dial, generated in code (no sample to license).
///
/// - `tick`: a short, dry detent click, a bright snap over a small body.
/// - `thunk`: the home notch, a lower and rounder knock.
///
/// Both end in silence with a short fade, and the two voices are mixed
/// separately so a tick never cuts off a thunk's tail (no pops). There is no
/// continuous tone, so fast spins never turn into a hum or buzz.
final class DialTickSynth {

    static let tickDuration: Float = 0.03
    static let thunkDuration: Float = 0.09

    private var node: AVAudioSourceNode?
    private var tickElapsed: Float = .greatestFiniteMagnitude
    private var tickLevel: Float = 0
    private var thunkElapsed: Float = .greatestFiniteMagnitude
    private var thunkLevel: Float = 0

    /// One sample of an ordinary notch tick at time `t` (seconds since the notch).
    /// `noise` is a white-noise value in -1…1 for the contact click.
    static func tickSample(at t: Float, intensity: Float, noise: Float) -> Float {
        guard t >= 0, t < tickDuration else { return 0 }
        let twoPi = 2 * Float.pi
        let snap = 0.5 * sin(twoPi * 3200 * t) * exp(-320 * t)
        let body = 0.35 * sin(twoPi * 1250 * t) * exp(-200 * t)
        let click = 0.3 * noise * exp(-2200 * t)
        return shaped(snap + body + click, t: t, duration: tickDuration, fadeLength: 0.005, intensity: intensity)
    }

    /// One sample of the home-notch thunk at time `t`.
    static func thunkSample(at t: Float, intensity: Float, noise: Float) -> Float {
        guard t >= 0, t < thunkDuration else { return 0 }
        let twoPi = 2 * Float.pi
        let knock = 0.5 * sin(twoPi * 700 * t) * exp(-90 * t)
        let body = 0.6 * sin(twoPi * 170 * t) * exp(-45 * t)
        let click = 0.3 * noise * exp(-1500 * t)
        return shaped(knock + body + click, t: t, duration: thunkDuration, fadeLength: 0.01, intensity: intensity)
    }

    private static func shaped(_ raw: Float, t: Float, duration: Float, fadeLength: Float, intensity: Float) -> Float {
        let fadeStart = duration - fadeLength
        let fade: Float = t > fadeStart ? (duration - t) / fadeLength : 1
        let value = raw * 0.7 * max(0, min(intensity, 1)) * fade
        return max(-1, min(1, value))
    }

    /// Attach the voice to `engine` the first time it's needed.
    func attachIfNeeded(to engine: AVAudioEngine, sampleRate: Double) {
        guard node == nil else { return }
        let dt = Float(1 / sampleRate)
        let source = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList in
            guard let self else { return noErr }
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            var tickT = self.tickElapsed
            var thunkT = self.thunkElapsed
            let tickLevel = self.tickLevel
            let thunkLevel = self.thunkLevel
            for frame in 0..<Int(frameCount) {
                var value: Float = 0
                if tickT < Self.tickDuration {
                    value += Self.tickSample(at: tickT, intensity: tickLevel, noise: Float.random(in: -1...1))
                    tickT += dt
                }
                if thunkT < Self.thunkDuration {
                    value += Self.thunkSample(at: thunkT, intensity: thunkLevel, noise: Float.random(in: -1...1))
                    thunkT += dt
                }
                value = max(-1, min(1, value))
                for buffer in buffers {
                    buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = value
                }
            }
            self.tickElapsed = tickT
            self.thunkElapsed = thunkT
            return noErr
        }
        engine.attach(source)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        engine.connect(source, to: engine.mainMixerNode, format: format)
        node = source
    }

    /// Start a tick (or the home thunk) from the top at the given loudness (0…1).
    func trigger(intensity: Double, isHome: Bool) {
        let level = Float(max(0, min(intensity, 1)))
        if isHome {
            thunkLevel = level
            thunkElapsed = 0
        } else {
            tickLevel = level
            tickElapsed = 0
        }
    }
}
