import AVFoundation
import UIKit
import PlayerCore

/// Выбирает движок по файлу. Всё, что открывает AVPlayer, идёт через него, как раньше
/// («картинка в картинке» тоже); mpv берётся только для чужих контейнеров и после отказа по формату.
@MainActor
final class SwitchingEngine: PlayerEngine {
    var onEvent: ((EngineEvent) -> Void)?
    private let container = EngineContainer()
    var videoView: UIView { container }

    private let system = AVPlayerEngine()
    private var mpv: MPVEngine?
    private(set) var usesMPV = false
    private var source: MediaSource?
    private var controlsCover = 0.0

    private var current: PlayerEngine { if usesMPV, let mpv { return mpv }; return system }

    /// Контейнеры, которые AVPlayer не читает.
    nonisolated static func needsMPV(fileName: String) -> Bool {
        MediaSupport.refusal(fileName: fileName) != nil
    }

    init() {
        system.onEvent = { [weak self] event in self?.systemEvent(event) }
        container.show(system.videoView)
    }

    private func systemEvent(_ event: EngineEvent) {
        guard !usesMPV else { return }
        if case .failed = event, system.formatUnsupported, let source, source.fileURL != nil {
            system.unload()
            loadMPV(source)
            return
        }
        onEvent?(event)
    }

    func load(_ source: MediaSource) {
        self.source = source
        if let url = source.fileURL, Self.needsMPV(fileName: url.lastPathComponent) {
            system.unload()
            loadMPV(source)
        } else {
            leaveMPV()
            usesMPV = false
            container.show(system.videoView)
            system.load(source)
        }
    }

    private func loadMPV(_ source: MediaSource) {
        if mpv == nil {
            mpv = MPVEngine()
            mpv?.onEvent = { [weak self] event in if self?.usesMPV == true { self?.onEvent?(event) } }
        }
        guard let mpv else {
            onEvent?(.failed(String(localized: "Не удалось открыть видео: файл повреждён или его кодек не поддерживается.")))
            return
        }
        mpv.speed = system.speed
        mpv.volume = system.volume
        mpv.setControlsCover(controlsCover)
        usesMPV = true
        container.show(mpv.videoView)
        mpv.load(source)
    }

    /// mpv выгружается целиком: он держит декодер, память и звуковой выход.
    private func leaveMPV() {
        guard let old = mpv else { return }
        mpv = nil
        usesMPV = false
        // Его звуковой выход при закрытии выключает сессию: включаем обратно.
        old.shutdown(completion: { [weak self] in if self?.source != nil { AudioSessionControl.activate() } })
    }

    func unload() {
        source = nil
        system.unload()
        leaveMPV()
        container.show(system.videoView)
    }

    func shutdown() {
        source = nil
        system.shutdown()
        leaveMPV()
    }

    var currentTime: Double { current.currentTime }
    var isSeeking: Bool { current.isSeeking }
    var duration: Double { current.duration }
    var isPlaying: Bool { current.isPlaying }
    var speed: Double {
        get { current.speed }
        set { system.speed = newValue; mpv?.speed = newValue }
    }
    var volume: Double {
        get { current.volume }
        set { system.volume = newValue; mpv?.volume = newValue }
    }
    var media: EngineMedia? { current.media }
    var pictureInPictureLayer: AVPlayerLayer? { current.pictureInPictureLayer }
    func play() { current.play() }
    func pause() { current.pause() }
    func seek(to time: Double, exact: Bool) { current.seek(to: time, exact: exact) }
    func step(frames: Int) { current.step(frames: frames) }
    func tracks() async -> TrackList { await current.tracks() }
    func selectAudio(_ id: Int) { current.selectAudio(id) }
    func selectSubtitle(_ id: Int?) { current.selectSubtitle(id) }
    func setControlsCover(_ points: Double) {
        controlsCover = points
        mpv?.setControlsCover(points)
    }
    var clipAudioTrack: Int32? { current.clipAudioTrack }
    func setNightSound(_ on: Bool) async -> Bool { await current.setNightSound(on) }
    var nightSoundUnsupported: Bool { current.nightSoundUnsupported }
    func setBackgroundPlayback(_ allowed: Bool) { current.setBackgroundPlayback(allowed) }
    func setVideoAttached(_ attached: Bool) { current.setVideoAttached(attached) }
}

/// Постоянный вид на экране: внутри вид того движка, что сейчас играет.
final class EngineContainer: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { nil }

    func show(_ view: UIView) {
        guard view.superview !== self else { return }
        subviews.forEach { $0.removeFromSuperview() }
        view.frame = bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(view)
    }
}
