import CoreMotion
import Foundation

/// Records AirPods head motion (attitude, rotation rate, acceleration) during a dictation, when the
/// user turns it on. Saved next to the mouth clip so we can later test whether motion helps lip
/// reading. About 25 samples a second, roughly 1 KB/s, kept only on this Mac.
final class HeadMotion: @unchecked Sendable {
    struct Sample: Codable {
        let t: Double
        let pitch, roll, yaw: Double
        let rx, ry, rz: Double
        let ax, ay, az: Double
    }

    private let manager = CMHeadphoneMotionManager()
    private let queue = OperationQueue()
    private let lock = NSLock()
    private var samples: [Sample] = []
    private var started = Date()

    var isAvailable: Bool { manager.isDeviceMotionAvailable }
    static var authorized: Bool { CMHeadphoneMotionManager.authorizationStatus() == .authorized }

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        lock.lock(); samples = []; started = Date(); lock.unlock()
        queue.maxConcurrentOperationCount = 1
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let self, let m = motion else { return }
            let s = Sample(t: Date().timeIntervalSince(self.started),
                           pitch: m.attitude.pitch, roll: m.attitude.roll, yaw: m.attitude.yaw,
                           rx: m.rotationRate.x, ry: m.rotationRate.y, rz: m.rotationRate.z,
                           ax: m.userAcceleration.x, ay: m.userAcceleration.y, az: m.userAcceleration.z)
            self.lock.lock(); self.samples.append(s); self.lock.unlock()
        }
    }

    /// Stops and returns what was recorded (empty if AirPods weren't in).
    func stop() -> [Sample] {
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
        lock.lock(); defer { samples = []; lock.unlock() }   // never hand the same motion to a later clip
        return samples
    }

    /// Starting updates once shows macOS's Motion permission prompt.
    func requestPermission() {
        guard manager.isDeviceMotionAvailable else { return }
        manager.startDeviceMotionUpdates(to: queue) { [weak self] _, _ in self?.manager.stopDeviceMotionUpdates() }
    }
}
