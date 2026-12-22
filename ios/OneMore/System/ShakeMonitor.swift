import CoreMotion
import PlayerCore

/// Встряхивание для «Уснул?». Акселерометр включён только пока идёт таймер сна.
@MainActor
final class ShakeMonitor {
    private let motion = CMMotionManager()
    private var detector = ShakeDetector()
    var onShake: (() -> Void)?

    func start() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.accelerometerUpdateInterval = 0.05
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let a = data.acceleration
            let time = data.timestamp
            Task { @MainActor in
                guard let self else { return }
                if self.detector.feed(x: a.x, y: a.y, z: a.z, time: time) { self.onShake?() }
            }
        }
    }

    func stop() {
        motion.stopAccelerometerUpdates()
    }
}
