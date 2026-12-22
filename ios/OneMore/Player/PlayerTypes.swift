import UIKit
import PlayerCore

/// Что открыть и что идёт вокруг.
struct PlayRequest: Identifiable {
    let id = UUID()
    let item: VideoItem
    /// Видео той же папки или списка в порядке сортировки.
    let queue: [VideoItem]
    /// Папка для разметки заставки. nil: общий список «Фото», папки нет.
    let folderKey: String?
}

enum PlayerSheet: String, Identifiable {
    case sound, more, frameMap, lineSearch
    var id: String { rawValue }
}

struct NextCard: Equatable {
    var itemID: String
    var name: String
    /// nil: без отсчёта, запуск по кнопке.
    var secondsLeft: Int?
}

struct SeekBadge: Equatable {
    var side: GestureSide
    var text: String
}

struct LevelHUD: Equatable {
    var kind: LevelKind
    var value: Double
}

struct RecapFrame: Identifiable {
    var id: Double { time }
    let time: Double
    let image: UIImage
}

enum SilenceState: Equatable {
    case off, analyzing, ready, failed
}

enum ClipState: Equatable {
    case idle, working
    case done(URL)
    case failed(String)
}
