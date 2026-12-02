import Testing
import Foundation
@testable import Hapticle

/// The rumble felt while pulling a blob.
struct BlobHapticsTests {

    @Test func pullHapticIsFeltFromTheFirstTouch() {
        let start = BlobModel.stretchHaptic(tension: 0)
        #expect(start.intensity >= 0.1)
    }

    @Test func pullHapticBuildsSteadilyTowardTheSplit() {
        let samples = stride(from: 0.0, through: 1.0, by: 0.1).map { BlobModel.stretchHaptic(tension: $0) }
        for (a, b) in zip(samples, samples.dropFirst()) {
            #expect(b.intensity > a.intensity)
            #expect(b.sharpness >= a.sharpness)
        }
        // Clearly stronger right before the split than at first touch.
        #expect(samples.last!.intensity - samples.first!.intensity >= 0.5)
        #expect(samples.last!.intensity <= 1)
    }

    @Test func pullHapticClampsOutOfRangeTension() {
        #expect(BlobModel.stretchHaptic(tension: -1) == BlobModel.stretchHaptic(tension: 0))
        #expect(BlobModel.stretchHaptic(tension: 3) == BlobModel.stretchHaptic(tension: 1))
    }

    @Test func blobNoLongerUsesTheBuzzingSquelchTone() throws {
        // The stretch used to drive a rising 80–320Hz tone, heard as a buzz
        // before the pop. The Blob should stay silent until the pop.
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Hapticle/Fidgets/Blob/BlobModel.swift"), encoding: .utf8)
        #expect(!source.contains("Oscillator"))
    }
}
