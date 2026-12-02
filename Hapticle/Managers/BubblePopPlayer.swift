//
//  BubblePopPlayer.swift
//  Hapticle
//
//  Plays the bundled bubble-pop sample for Bubble Wrap. A small pool of
//  voices lets quick pops overlap instead of cutting each other off, and
//  each pop gets a slightly different pitch so a swipe doesn't sound robotic.
//

import AVFoundation
import AudioToolbox

final class BubblePopPlayer {
    static let shared = BubblePopPlayer()

    /// Bundled sample name (Fidgets/BubbleWrap/Sounds/bubble-pop.caf).
    static let resource = "bubble-pop"
    /// Pitch spread for each pop, in cents either side of the original.
    static let pitchSpread: Float = 150
    private static let voiceCount = 6

    private let engine = AVAudioEngine()
    private var buffer: AVAudioPCMBuffer?
    private var voices: [(player: AVAudioPlayerNode, varispeed: AVAudioUnitVarispeed)] = []
    private var nextVoice = 0

    private init() {
        // SoundManager sets up the shared audio session (playback, mix with others).
        _ = SoundManager.shared
        guard let url = Bundle.main.url(forResource: Self.resource, withExtension: "caf"),
              let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil
        else { return }

        self.buffer = buffer
        for _ in 0..<Self.voiceCount {
            let player = AVAudioPlayerNode()
            let varispeed = AVAudioUnitVarispeed()
            engine.attach(player)
            engine.attach(varispeed)
            engine.connect(player, to: varispeed, format: buffer.format)
            engine.connect(varispeed, to: engine.mainMixerNode, format: buffer.format)
            voices.append((player, varispeed))
        }
        try? engine.start()
    }

    /// Playback rate for a pop: `random` in 0...1 maps across ±`pitchSpread`
    /// cents. Out-of-range input is clamped.
    static func rate(random: Float) -> Float {
        let cents = (min(max(random, 0), 1) * 2 - 1) * pitchSpread
        return pow(2, cents / 1200)
    }

    /// Most pops a single burst plays, so a long swipe crackles instead of
    /// stacking into a wall of noise.
    static let maxBurstPops = 4
    /// Gap between pops in a burst, in seconds.
    static let burstSpacing: ClosedRange<Double> = 0.018...0.032

    /// Start times for a burst of `count` pops: the first plays now, the rest
    /// follow a few tens of milliseconds apart, like a handful of bubbles
    /// giving way under a squeeze. `random` supplies 0...1 values for the gaps.
    static func burstOffsets(count: Int, random: () -> Double = { .random(in: 0...1) }) -> [TimeInterval] {
        let pops = min(max(count, 0), maxBurstPops)
        guard pops > 0 else { return [] }
        var offsets: [TimeInterval] = [0]
        let span = burstSpacing.upperBound - burstSpacing.lowerBound
        for _ in 1..<pops {
            let gap = burstSpacing.lowerBound + span * min(max(random(), 0), 1)
            offsets.append(offsets[offsets.count - 1] + gap)
        }
        return offsets
    }

    /// Several bubbles popped together (a swipe): a quick crackle of pops,
    /// each a little quieter and at its own pitch.
    func playBurst(count: Int) {
        for (i, offset) in Self.burstOffsets(count: count).enumerated() {
            let volume = Float(1.0 - 0.12 * Double(i))
            if offset == 0 {
                play(volume: volume)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + offset) { [weak self] in
                    self?.play(volume: volume)
                }
            }
        }
    }

    /// Play one pop. Falls back to the system tick if the sample is missing.
    func play(volume: Float = 1) {
        guard let buffer, !voices.isEmpty else {
            AudioServicesPlaySystemSound(1104)
            return
        }
        if !engine.isRunning { try? engine.start() }

        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.varispeed.rate = Self.rate(random: Float.random(in: 0...1))
        voice.player.volume = volume
        voice.player.stop()
        voice.player.scheduleBuffer(buffer, at: nil, options: [])
        voice.player.play()
    }
}
