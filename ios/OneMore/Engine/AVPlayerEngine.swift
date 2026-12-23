import AVFoundation
import UIKit
import PlayerCore

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

@MainActor
final class AVPlayerEngine: PlayerEngine {
    var onEvent: ((EngineEvent) -> Void)?

    private let player = AVPlayer()
    private let layerView = PlayerLayerView()
    private var item: AVPlayerItem?
    private var statusObservation: NSKeyValueObservation?
    private var sizeObservation: NSKeyValueObservation?
    private var controlObservation: NSKeyValueObservation?
    private var timeObserver: Any?
    private var endObservers: [NSObjectProtocol] = []

    private var wantsPlay = false
    private var scheduler = SeekScheduler()
    private var requestedTime = 0.0
    /// Растёт при смене видео: ответы от прошлого отбрасываются.
    private var generation = 0
    private var audioGroup: AVMediaSelectionGroup?
    private var subtitleGroup: AVMediaSelectionGroup?
    private var subtitlesSettled = false
    private var nightContexts: [NightSoundContext] = []

    private(set) var duration = 0.0

    var videoView: UIView { layerView }
    var media: EngineMedia? { item.map { .asset($0.asset) } }

    /// Отказ именно из-за формата: такой файл стоит отдать mpv.
    var formatUnsupported: Bool {
        guard let error = item?.error as? AVError else { return false }
        return [.fileFormatNotRecognized, .decoderNotFound, .fileTypeDoesNotSupportSampleReferences].contains(error.code)
    }
    var pictureInPictureLayer: AVPlayerLayer? { layerView.playerLayer }
    var isPlaying: Bool { wantsPlay }
    var isSeeking: Bool { scheduler.isBusy }

    var speed = 1.0 {
        didSet {
            player.defaultRate = Float(speed)
            if wantsPlay { player.rate = Float(speed) }
        }
    }

    var volume: Double {
        get { Double(player.volume) }
        set { player.volume = Float(min(1, max(0, newValue))) }
    }

    var currentTime: Double {
        if scheduler.isBusy { return requestedTime }
        let t = player.currentTime().seconds
        return t.isFinite ? max(0, t) : 0
    }

    init() {
        layerView.playerLayer.player = player
        layerView.playerLayer.videoGravity = .resizeAspect
        layerView.isUserInteractionEnabled = false
        controlObservation = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.controlStatusChanged() }
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
                                                      queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onEvent?(.time) }
        }
    }

    func load(_ source: MediaSource) {
        unload()
        let asset: AVAsset
        switch source {
        case .url(let url): asset = AVURLAsset(url: url)
        case .asset(let a): asset = a
        }
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain
        self.item = item
        let current = generation

        statusObservation = item.observe(\.status) { [weak self] _, _ in
            Task { @MainActor in self?.statusChanged(current) }
        }
        sizeObservation = item.observe(\.presentationSize) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, current == self.generation, let size = self.item?.presentationSize,
                      size.width > 0 else { return }
                self.onEvent?(.sizeChanged(size))
            }
        }
        let center = NotificationCenter.default
        endObservers = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, current == self.generation else { return }
                    self.wantsPlay = false
                    self.onEvent?(.ended)
                }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, current == self.generation else { return }
                    self.fail()
                }
            }
        ]
        player.replaceCurrentItem(with: item)
    }

    func shutdown() {
        unload()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        controlObservation = nil
        layerView.playerLayer.player = nil
    }

    func unload() {
        generation += 1
        wantsPlay = false
        player.pause()
        statusObservation = nil
        sizeObservation = nil
        endObservers.forEach { NotificationCenter.default.removeObserver($0) }
        endObservers = []
        player.replaceCurrentItem(with: nil)
        item = nil
        subtitlesSettled = false
        duration = 0
        requestedTime = 0
        scheduler.reset()
        audioGroup = nil
        subtitleGroup = nil
        nightContexts = []
    }

    private func statusChanged(_ current: Int) {
        guard current == generation, let item else { return }
        switch item.status {
        case .readyToPlay:
            guard duration == 0 else { return }
            let seconds = item.duration.seconds
            duration = seconds.isFinite && seconds > 0 ? seconds : 0
            onEvent?(.ready(duration: duration, size: item.presentationSize))
            checkAudio(item.asset, current)
        case .failed:
            fail()
        default:
            break
        }
    }

    private func fail() {
        wantsPlay = false
        onEvent?(.failed(String(localized: "Не удалось открыть видео: файл повреждён или его кодек не поддерживается.")))
    }

    /// Например, DTS: картинка идёт, а звука нет. Об этом надо сказать.
    private func checkAudio(_ asset: AVAsset, _ current: Int) {
        Task {
            guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else { return }
            for track in tracks {
                if (try? await track.load(.isPlayable)) != false { return }
            }
            if current == generation {
                onEvent?(.warning(String(localized: "iPhone не воспроизводит звук этого файла. Видео пойдёт без звука")))
            }
        }
    }

    private func controlStatusChanged() {
        switch player.timeControlStatus {
        case .paused: wantsPlay = false
        case .playing: wantsPlay = true
        default: break
        }
        onEvent?(.playingChanged)
    }

    func play() {
        guard item != nil else { return }
        if duration > 0 && currentTime >= duration - 0.05 { seek(to: 0, exact: true) }
        wantsPlay = true
        player.defaultRate = Float(speed)
        player.play()
        onEvent?(.playingChanged)
    }

    func pause() {
        wantsPlay = false
        player.pause()
        onEvent?(.playingChanged)
    }

    func seek(to time: Double, exact: Bool) {
        guard item != nil else { return }
        requestedTime = clampTime(time, duration: duration)
        if let request = scheduler.request(.init(time: requestedTime, exact: exact)) {
            perform(request)
        }
    }

    private func perform(_ request: SeekScheduler.Request) {
        let current = generation
        let tolerance = request.exact ? CMTime.zero : CMTime(seconds: 0.5, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: request.time, preferredTimescale: 600),
                    toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                guard let self, current == self.generation else { return }
                if let next = self.scheduler.finished() {
                    self.perform(next)
                } else {
                    self.onEvent?(.time)
                }
            }
        }
    }

    func step(frames: Int) {
        pause()
        item?.step(byCount: frames)
    }

    func tracks() async -> TrackList {
        guard let item else { return TrackList() }
        let current = generation
        let audio = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
        guard current == generation else { return TrackList() }
        audioGroup = audio
        subtitleGroup = legible
        if let legible, !subtitlesSettled {
            subtitlesSettled = true
            silenceSubtitles(item, legible)
        }
        var list = TrackList()
        let locale = AppLanguage.locale
        if let group = audioGroup {
            list.audio = group.options.enumerated().map {
                TrackOption(id: $0.offset, name: $0.element.displayName(with: locale), language: $0.element.extendedLanguageTag)
            }
            list.selectedAudio = item.currentMediaSelection.selectedMediaOption(in: group)
                .flatMap { group.options.firstIndex(of: $0) }
        }
        if let group = subtitleGroup {
            list.subtitles = group.options.enumerated().map {
                TrackOption(id: $0.offset, name: $0.element.displayName(with: locale), language: $0.element.extendedLanguageTag)
            }
            list.selectedSubtitle = item.currentMediaSelection.selectedMediaOption(in: group)
                .flatMap { group.options.firstIndex(of: $0) }
        }
        return list
    }

    func selectAudio(_ id: Int) {
        guard let item, let group = audioGroup, group.options.indices.contains(id) else { return }
        item.select(group.options[id], in: group)
    }

    func selectSubtitle(_ id: Int?) {
        guard let item, let group = subtitleGroup else { return }
        if let id, group.options.indices.contains(id) {
            item.select(group.options[id], in: group)
        } else {
            item.select(nil, in: group)
        }
    }

    /// Дорожка с пометкой «по умолчанию» в MP4 и MOV не показывается сама, пока её не выберут.
    /// Кроме случая, когда зритель включил субтитры в настройках системы, и дорожки из одних форсированных.
    private func silenceSubtitles(_ item: AVPlayerItem, _ group: AVMediaSelectionGroup) {
        guard !UIAccessibility.isClosedCaptioningEnabled else { return }
        let chosen = item.currentMediaSelection.selectedMediaOption(in: group)
        guard chosen?.hasMediaCharacteristic(.containsOnlyForcedSubtitles) != true else { return }
        // Явный выбор «без субтитров» снимает и автоматический выбор системы.
        item.select(nil, in: group)
    }

    func setControlsCover(_ points: Double) {}

    var clipAudioTrack: Int32? {
        // Выбор дорожки включает и выключает AVPlayerItemTrack.
        let audio = (item?.tracks ?? []).filter { $0.assetTrack?.mediaType == .audio }
        return ClipRules.audioTrack(all: audio.compactMap { $0.assetTrack?.trackID },
                                    enabled: audio.filter { $0.isEnabled }.compactMap { $0.assetTrack?.trackID })
    }

    var nightSoundUnsupported: Bool {
        nightContexts.contains { $0.unsupported }
    }

    func setNightSound(_ on: Bool) async -> Bool {
        guard let item else { return false }
        if !on {
            item.audioMix = nil
            nightContexts = []
            return true
        }
        let current = generation
        guard let tracks = try? await item.asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
              current == generation,
              let result = NightSoundTap.makeMix(tracks: tracks) else { return false }
        item.audioMix = result.mix
        nightContexts = result.contexts
        return true
    }

    func setBackgroundPlayback(_ allowed: Bool) {
        player.audiovisualBackgroundPlaybackPolicy = allowed ? .continuesIfPossible : .pauses
    }

    func setVideoAttached(_ attached: Bool) {
        layerView.playerLayer.player = attached ? player : nil
    }
}
