import AppKit

struct TrackOption: Identifiable, Equatable {
    let id: Int
    let name: String
    var language: String? = nil
    /// Путь, если дорожка из отдельного файла.
    var file: String? = nil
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

/// Те же обязанности, что у PlayerEngine на iPhone, чтобы экран плеера переносился без переделки.
@MainActor
protocol PlayerEngine: AnyObject {
    var onEvent: ((EngineEvent) -> Void)? { get set }
    var videoView: NSView { get }
    var currentTime: Double { get }
    var isSeeking: Bool { get }
    var duration: Double { get }
    var isPlaying: Bool { get }
    var speed: Double { get set }
    /// 1 = 100 %, до 2.
    var volume: Double { get set }

    func load(_ url: URL)
    func unload()
    /// Асинхронно: уничтожение mpv может ждать главный поток, блокировать его нельзя.
    func shutdown(completion: (() -> Void)?)
    func play()
    func pause()
    func seek(to time: Double, exact: Bool)
    func step(frames: Int)
    func tracks() async -> TrackList
    func selectAudio(_ id: Int)
    func selectSubtitle(_ id: Int?)
    func addSubtitle(_ url: URL, select: Bool)
}
