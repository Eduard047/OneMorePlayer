import AppKit
import MediaPlayer

/// Медиаклавиши и «Исполняется».
@MainActor
final class NowPlaying {
    private weak var model: PlayerModel?

    init(model: PlayerModel) {
        self.model = model
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (PlayerModel) -> Void) {
            command.addTarget { [weak model] _ in
                guard let model else { return .commandFailed }
                Task { @MainActor in action(model) }
                return .success
            }
        }
        on(center.togglePlayPauseCommand) { $0.togglePlay() }
        on(center.playCommand) { $0.play() }
        on(center.pauseCommand) { $0.pause() }
        on(center.nextTrackCommand) { $0.playNext() }
        on(center.previousTrackCommand) { $0.playPrevious() }
        center.skipForwardCommand.preferredIntervals = [5]
        center.skipBackwardCommand.preferredIntervals = [5]
        on(center.skipForwardCommand) { $0.seek(by: 5) }
        on(center.skipBackwardCommand) { $0.seek(by: -5) }
        center.changePlaybackPositionCommand.addTarget { [weak model] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            Task { @MainActor in model?.seek(to: time, exact: true) }
            return .success
        }
        model.onChange = { [weak self] in self?.update() }
    }

    func update() {
        guard let model, model.url != nil else { return }
        let info = MPNowPlayingInfoCenter.default()
        info.nowPlayingInfo = [
            MPMediaItemPropertyTitle: model.title,
            MPMediaItemPropertyPlaybackDuration: model.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: model.position,
            MPNowPlayingInfoPropertyPlaybackRate: model.isPlaying ? model.engine.speed : 0,
        ]
        info.playbackState = model.isPlaying ? .playing : .paused
    }
}
