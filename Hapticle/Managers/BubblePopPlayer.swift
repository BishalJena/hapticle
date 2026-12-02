//
//  BubblePopPlayer.swift
//  Hapticle
//
//  Plays Beatrice's own bubble-wrap recordings for Bubble Wrap:
//  - four single pops, picked at random (never the same one twice in a row)
//    for a tap or a bubble crossed on a slow swipe;
//  - two multi-pop clips for a fast swipe that pops several bubbles at once.
//  All clips are trimmed, high-passed and peak-normalised. A small pool of
//  voices lets quick pops overlap, and each pop gets a small pitch nudge.
//

import AVFoundation
import AudioToolbox

final class BubblePopPlayer {
    static let shared = BubblePopPlayer()

    /// What to play for one touch event.
    enum Sound: Equatable {
        /// One single pop, from the variant at this index.
        case single(variant: Int)
        /// A short double-pop clip (2–3 bubbles at once).
        case shortBurst
        /// A longer crackle clip (4 or more bubbles at once).
        case longBurst
    }

    /// Bundled clips in Fidgets/BubbleWrap/Sounds.
    static let singleResources = ["bubble-pop-1", "bubble-pop-2", "bubble-pop-3", "bubble-pop-4"]
    static let shortBurstResource = "bubble-burst-short"
    static let longBurstResource = "bubble-burst-long"
    static var allResources: [String] { singleResources + [shortBurstResource, longBurstResource] }

    /// Small pitch nudge either side of the recording, in cents. The real
    /// variants supply most of the variety, so this stays subtle.
    static let pitchSpread: Float = 60
    private static let voiceCount = 6

    private let engine = AVAudioEngine()
    private var singles: [AVAudioPCMBuffer] = []
    private var shortBurst: AVAudioPCMBuffer?
    private var longBurst: AVAudioPCMBuffer?
    private var voices: [(player: AVAudioPlayerNode, varispeed: AVAudioUnitVarispeed)] = []
    private var nextVoice = 0
    private var lastVariant: Int?

    private init() {
        // SoundManager sets up the shared audio session (playback, mix with others).
        _ = SoundManager.shared
        singles = Self.singleResources.compactMap(Self.load)
        shortBurst = Self.load(Self.shortBurstResource)
        longBurst = Self.load(Self.longBurstResource)
        guard let format = singles.first?.format ?? shortBurst?.format ?? longBurst?.format else { return }

        for _ in 0..<Self.voiceCount {
            let player = AVAudioPlayerNode()
            let varispeed = AVAudioUnitVarispeed()
            engine.attach(player)
            engine.attach(varispeed)
            engine.connect(player, to: varispeed, format: format)
            engine.connect(varispeed, to: engine.mainMixerNode, format: format)
            voices.append((player, varispeed))
        }
        try? engine.start()
    }

    static func load(_ resource: String) -> AVAudioPCMBuffer? {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "caf"),
              let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil
        else { return nil }
        return buffer
    }

    // MARK: Choosing a sound (pure, tested)

    /// The sound for `count` bubbles popped in one touch event.
    /// `random` picks the single-pop variant; it never repeats `previous`.
    static func sound(forPopCount count: Int,
                      previous: Int? = nil,
                      random: (Int) -> Int = { Int.random(in: 0..<$0) }) -> Sound? {
        switch count {
        case ..<1: return nil
        case 1: return .single(variant: nextVariant(previous: previous, random: random))
        case 2...3: return .shortBurst
        default: return .longBurst
        }
    }

    /// A random single-pop variant that differs from `previous`.
    static func nextVariant(previous: Int?, random: (Int) -> Int) -> Int {
        let n = singleResources.count
        guard n > 1 else { return 0 }
        guard let previous, (0..<n).contains(previous) else { return min(max(random(n), 0), n - 1) }
        // Pick from the other n-1 variants, then skip over `previous`.
        let pick = min(max(random(n - 1), 0), n - 2)
        return pick >= previous ? pick + 1 : pick
    }

    /// Playback rate for a pop: `random` in 0...1 maps across ±`pitchSpread`
    /// cents. Out-of-range input is clamped.
    static func rate(random: Float) -> Float {
        let cents = (min(max(random, 0), 1) * 2 - 1) * pitchSpread
        return pow(2, cents / 1200)
    }

    // MARK: Playback

    /// Play the right sound for `count` bubbles popped in one touch event.
    func play(popCount count: Int) {
        guard let sound = Self.sound(forPopCount: count, previous: lastVariant) else { return }
        switch sound {
        case .single(let variant):
            lastVariant = variant
            play(singles.indices.contains(variant) ? singles[variant] : nil, volume: 1)
        case .shortBurst:
            play(shortBurst, volume: 1)
        case .longBurst:
            play(longBurst, volume: 1)
        }
    }

    /// Falls back to the system tick if a clip is missing.
    private func play(_ buffer: AVAudioPCMBuffer?, volume: Float) {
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
