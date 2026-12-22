import AVFoundation
import UIKit

/// Откуда берётся видео.
enum MediaSource: @unchecked Sendable {
    case url(URL)
    case asset(AVAsset)
}

struct TrackOption: Identifiable, Equatable {
    let id: Int
    let name: String
    var language: String? = nil
}

struct TrackList: Equatable {
    var audio: [TrackOption] = []
    var selectedAudio: Int?
    var subtitles: [TrackOption] = []
    var selectedSubtitle: Int?
}

enum EngineEvent {
    case ready(duration: Double, size: CGSize)
    case sizeChanged(CGSize)
    case time
    case playingChanged
    case ended
    case warning(String)
    case failed(String)
}

/// Движок воспроизведения. Первая реализация: AVPlayerEngine (MP4, MOV, M4V).
/// Второй движок (для MKV и других форматов) должен реализовать этот же протокол.
@MainActor
protocol PlayerEngine: AnyObject {
    var onEvent: ((EngineEvent) -> Void)? { get set }
    var videoView: UIView { get }
    var currentTime: Double { get }
    /// Перемотка ещё не доехала: currentTime пока показывает, куда просили.
    var isSeeking: Bool { get }
    var duration: Double { get }
    /// Видео должно идти (даже если сейчас догружается).
    var isPlaying: Bool { get }
    var speed: Double { get set }
    var volume: Double { get set }
    /// Для кадров, анализа звука и вырезания. У другого движка может быть nil.
    var asset: AVAsset? { get }
    var pictureInPictureLayer: AVPlayerLayer? { get }

    func load(_ source: MediaSource)
    func unload()
    /// Освободить всё. После этого движок не используют.
    func shutdown()
    func play()
    func pause()
    func seek(to time: Double, exact: Bool)
    func step(frames: Int)
    func tracks() async -> TrackList
    func selectAudio(_ id: Int)
    func selectSubtitle(_ id: Int?)
    /// Выбранная звуковая дорожка файла для вырезания. nil: копировать все как есть.
    var clipAudioTrack: Int32? { get }
    /// false, если включить не получилось.
    func setNightSound(_ on: Bool) async -> Bool
    var nightSoundUnsupported: Bool { get }
    func setBackgroundPlayback(_ allowed: Bool)
    /// В фоне картинку отсоединяют, чтобы звук не останавливался.
    func setVideoAttached(_ attached: Bool)
}
