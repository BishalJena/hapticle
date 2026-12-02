import Testing
import Foundation
@testable import Hapticle

struct MagnetClackTests {
    private func peak(from start: Float, to end: Float) -> Float {
        var maxValue: Float = 0
        var t = start
        while t < end {
            maxValue = max(maxValue, abs(MagnetClackSynth.sample(at: t, intensity: 1, noise: 0)))
            t += 1 / 44_100
        }
        return maxValue
    }

    @Test func clackIsShortAndEndsInSilence() {
        #expect(MagnetClackSynth.duration <= 0.2)
        #expect(MagnetClackSynth.sample(at: MagnetClackSynth.duration, intensity: 1, noise: 1) == 0)
        #expect(MagnetClackSynth.sample(at: -0.01, intensity: 1, noise: 1) == 0)
        #expect(peak(from: MagnetClackSynth.duration - 0.002, to: MagnetClackSynth.duration) < 0.01)
    }

    @Test func clackHasAStrikeAndASmallerRebound() {
        let first = peak(from: 0, to: 0.01)
        let rebound = peak(from: MagnetClackSynth.reboundDelay, to: MagnetClackSynth.reboundDelay + 0.01)
        let gap = abs(MagnetClackSynth.sample(at: MagnetClackSynth.reboundDelay - 0.002, intensity: 1, noise: 0))
        #expect(first > 0.3)
        #expect(rebound > gap)
        #expect(rebound < first)
    }

    @Test func clackScalesWithIntensityAndNeverClips() {
        let loud = abs(MagnetClackSynth.sample(at: 0.002, intensity: 1, noise: 1))
        let soft = abs(MagnetClackSynth.sample(at: 0.002, intensity: 0.3, noise: 1))
        #expect(soft < loud)
        #expect(MagnetClackSynth.sample(at: 0.002, intensity: 0, noise: 1) == 0)
        var t: Float = 0
        while t < MagnetClackSynth.duration {
            #expect(abs(MagnetClackSynth.sample(at: t, intensity: 5, noise: 1)) <= 1)
            t += 0.0005
        }
    }
}

struct MagnetPuckGeometryTests {
    @Test func puckMatchesTheDesignSize() {
        #expect(MagnetPuck.diameter == 70)
    }

    @Test func holeSitsInsideTheRedRingInsideThePuck() {
        #expect(MagnetPuck.holeDiameter > 0)
        #expect(MagnetPuck.holeDiameter < MagnetPuck.redRingDiameter)
        #expect(MagnetPuck.redRingDiameter < MagnetPuck.diameter - MagnetPuck.bevelWidth * 2)
        // Hole edge meets the red ring exactly, so no steel shows between them.
        #expect(MagnetPuck.holeDiameter + MagnetPuck.redRingWidth * 2 == MagnetPuck.redRingDiameter)
    }
}
