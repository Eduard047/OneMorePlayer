import AVFoundation
import UIKit

/// Откуда берётся видео.
enum MediaSource: @unchecked Sendable {
    case url(URL)
    case asset(AVAsset)

    /// Файл на устройстве, если он есть: только такой может открыть mpv.
    var fileURL: URL? {
        switch self {
        case .url(let url): return url.isFileURL ? url : nil
        case .asset(let asset): return (asset as? AVURLAsset).flatMap { $0.url.isFileURL ? $0.url : nil }
        }
    }
}

/// Откуда берутся кадры, звук и фрагменты: у AVPlayer это AVAsset, у mpv сам файл.
enum EngineMedia: @unchecked Sendable {
    case asset(AVAsset)
    case file(URL)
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
    /// Реплика встроенной дорожки (только второй движок); nil: сейчас ничего.
    case subtitle(String?)
    case playingChanged
    case ended
    case warning(String)
    case failed(String)
}

/// Движок воспроизведения. AVPlayerEngine (MP4, MOV, M4V) и MPVEngine (MKV, AVI,
/// WebM и другие); какой из них нужен, решает SwitchingEngine.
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
    /// Для кадров, анализа звука и вырезания. nil, пока ничего не открыто.
    var media: EngineMedia? { get }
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
    /// Панель плеера закрывает снизу столько точек (0: спрятана). Нужно только субтитрам-картинкам.
    func setControlsCover(_ points: Double)
    /// Выбранная звуковая дорожка файла для вырезания. nil: копировать все как есть.
    var clipAudioTrack: Int32? { get }
    /// false, если включить не получилось.
    func setNightSound(_ on: Bool) async -> Bool
    var nightSoundUnsupported: Bool { get }
    func setBackgroundPlayback(_ allowed: Bool)
    /// В фоне картинку отсоединяют, чтобы звук не останавливался.
    func setVideoAttached(_ attached: Bool)
}
