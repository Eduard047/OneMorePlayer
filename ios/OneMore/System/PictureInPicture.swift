import AVKit
import Combine

@MainActor
final class PictureInPicture: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    @Published private(set) var isPossible = false
    /// Включено или вот-вот включится.
    @Published private(set) var isActive = false

    private var controller: AVPictureInPictureController?
    private var observation: NSKeyValueObservation?
    var onStop: (() -> Void)?
    var onFailed: (() -> Void)?

    func attach(_ layer: AVPlayerLayer?) {
        guard controller == nil, let layer, AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        controller.delegate = self
        // Само включается при уходе домой.
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.controller = controller
        observation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] c, _ in
            let possible = c.isPictureInPicturePossible
            Task { @MainActor in self?.isPossible = possible }
        }
    }

    func start() {
        controller?.startPictureInPicture()
    }

    func shutdown() {
        controller?.stopPictureInPicture()
        observation = nil
        controller?.delegate = nil
        controller = nil
        isActive = false
        isPossible = false
    }

    // Система вызывает делегата на главном потоке.
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated { isActive = true }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        MainActor.assumeIsolated {
            isActive = false
            onStop?()
            onFailed?()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            isActive = false
            onStop?()
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        // Экран плеера не закрывался, восстанавливать нечего.
        completionHandler(true)
    }
}
