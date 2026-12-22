import Foundation
import PlayerCore

struct VideoItem: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case photo(localIdentifier: String)
        case file(URL)
    }

    /// Не зависит от путей внутри приложения: по нему хранится место просмотра.
    let id: String
    var name: String
    var source: Source
    /// Для файлов это папка на диске, для «Фото» значение "photos".
    var folderKey: String
    var folderName: String
    var date: Date
    var size: Int64
    /// 0, пока неизвестна.
    var duration: Double

    static let photosFolderKey = "photos"

    var sortEntry: LibrarySort.Entry {
        LibrarySort.Entry(name: name, date: date, size: size, duration: duration)
    }
}

/// Папка на вкладке «Папки»: папка с файлами или альбом «Фото».
struct VideoFolder: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var itemIDs: [String]
}
