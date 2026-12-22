import Foundation
import PlayerCore

/// Очередь на Mac: видео той же папки. mpv открывает больше форматов, чем iPhone.
enum VideoFiles {
    static let extensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "avi", "webm", "ts", "m2ts", "mts", "flv",
        "wmv", "mpg", "mpeg", "3gp", "ogv", "vob",
    ]

    static func isVideo(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    static func siblings(of url: URL) -> [URL] {
        let folder = url.deletingLastPathComponent()
        let all = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        var videos = all.filter(isVideo).map(\.standardizedFileURL)
        // Нет доступа к папке: в очереди хотя бы сам файл.
        if !videos.contains(url) { videos.append(url) }
        return videos.sorted { NaturalOrder.less($0.lastPathComponent, $1.lastPathComponent) }
    }
}
