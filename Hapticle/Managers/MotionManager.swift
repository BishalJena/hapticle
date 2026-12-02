import CoreMotion
import CoreGraphics

/// Streams device motion in screen coordinates (portrait: x right, y down),
/// in units of g. Device motion needs no permission prompt.
final class MotionManager {
    static let shared = MotionManager()

    static let updateInterval: TimeInterval = 1.0 / 60.0

    private let manager = CMMotionManager()

    /// `handler(gravity, userAcceleration, interval)` on the main queue.
    func start(_ handler: @escaping (CGVector, CGVector, TimeInterval) -> Void) {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = Self.updateInterval
        manager.startDeviceMotionUpdates(to: .main) { motion, _ in
            guard let motion else { return }
            // CoreMotion's y points up the screen; flip it to match UIKit.
            handler(CGVector(dx: motion.gravity.x, dy: -motion.gravity.y),
                    CGVector(dx: motion.userAcceleration.x, dy: -motion.userAcceleration.y),
                    Self.updateInterval)
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
