import Foundation
import MediaPlayer
import UIKit

/// Команды с гарнитуры, экрана блокировки и пункта управления.
@MainActor
protocol RemoteCommandHandling: AnyObject {
    func remotePlay()
    func remotePause()
    func remoteToggle()
    func remoteSkip(_ seconds: Double)
    func remoteSeek(to seconds: Double)
    func remoteNext()
    func remotePrevious()
}

@MainActor
final class NowPlayingController {
    private var targets: [(MPRemoteCommand, Any)] = []
    private var artwork: MPMediaItemArtwork?

    func setArtwork(_ image: UIImage?) {
        artwork = image.map(Self.makeArtwork)
    }

    /// Вне главного актора: картинку система запрашивает со своего потока.
    private nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    func start(_ handler: RemoteCommandHandling, step: Int) {
        stop()
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: step)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: step)]

        add(center.playCommand) { [weak handler] _ in
            Task { @MainActor in handler?.remotePlay() }
            return .success
        }
        add(center.pauseCommand) { [weak handler] _ in
            Task { @MainActor in handler?.remotePause() }
            return .success
        }
        add(center.togglePlayPauseCommand) { [weak handler] _ in
            Task { @MainActor in handler?.remoteToggle() }
            return .success
        }
        add(center.skipForwardCommand) { [weak handler] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? Double(step)
            Task { @MainActor in handler?.remoteSkip(interval) }
            return .success
        }
        add(center.skipBackwardCommand) { [weak handler] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? Double(step)
            Task { @MainActor in handler?.remoteSkip(-interval) }
            return .success
        }
        add(center.changePlaybackPositionCommand) { [weak handler] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            Task { @MainActor in handler?.remoteSeek(to: position) }
            return .success
        }
        add(center.nextTrackCommand) { [weak handler] _ in
            Task { @MainActor in handler?.remoteNext() }
            return .success
        }
        add(center.previousTrackCommand) { [weak handler] _ in
            Task { @MainActor in handler?.remotePrevious() }
            return .success
        }
    }

    private func add(_ command: MPRemoteCommand,
                     _ action: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        command.isEnabled = true
        targets.append((command, command.addTarget(handler: action)))
    }

    func update(title: String, duration: Double, position: Double, rate: Double,
                hasNext: Bool, hasPrevious: Bool) {
        guard !targets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = hasNext
        center.previousTrackCommand.isEnabled = hasPrevious
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func stop() {
        for (command, target) in targets { command.removeTarget(target) }
        targets = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
