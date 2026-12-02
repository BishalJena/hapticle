import Testing
import Foundation
import AVFoundation
@testable import Hapticle

/// The bubble-pop sample played when blobs split or merge.
struct BlobPopSoundTests {

    @Test func popSampleIsBundledAndShort() throws {
        let url = try #require(Bundle.main.url(forResource: SoundManager.blobPopResource,
                                               withExtension: "caf"))
        let file = try AVAudioFile(forReading: url)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        // Trimmed to just the pop so rapid splits don't pile up.
        #expect(seconds > 0.05)
        #expect(seconds < 0.3)
    }

    @Test func popPitchStaysWithinTheSpread() {
        let spread = SoundManager.blobPopPitchSpread
        let lowest = pow(2, -spread / 1200)
        let highest = pow(2, spread / 1200)

        #expect(abs(SoundManager.blobPopRate(random: 0.5) - 1) < 0.0001)
        #expect(abs(SoundManager.blobPopRate(random: 0) - lowest) < 0.0001)
        #expect(abs(SoundManager.blobPopRate(random: 1) - highest) < 0.0001)
        // Out-of-range input is clamped rather than producing wild pitches.
        #expect(SoundManager.blobPopRate(random: -3) == SoundManager.blobPopRate(random: 0))
        #expect(SoundManager.blobPopRate(random: 7) == SoundManager.blobPopRate(random: 1))
    }

    @Test func eachPopSoundsSlightlyDifferent() {
        let rates = Set((0..<20).map { _ in SoundManager.blobPopRate(random: Float.random(in: 0...1)) })
        #expect(rates.count > 1)
    }
}
