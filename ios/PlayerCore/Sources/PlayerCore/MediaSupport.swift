import Foundation

/// Поиск по имени в библиотеке: и видео, и папки.
public enum NameSearch {
    /// Пустой запрос подходит всему.
    public static func matches(_ name: String, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return needle.isEmpty || name.localizedCaseInsensitiveContains(needle)
    }
}

/// Что открывает системный движок AVPlayer.
public enum MediaSupport {
    public static let playable: Set<String> = ["mp4", "mov", "m4v"]
    public static let knownUnplayable: Set<String> = ["mkv", "avi", "webm", "flv", "wmv", "ts", "mpg", "mpeg", "ogv", "rmvb", "3gp"]
    public static let subtitles: Set<String> = ["srt", "vtt"]

    /// Всё, что показывается в библиотеке: неподдерживаемое тоже, с понятным объяснением.
    public static func isVideo(fileName: String) -> Bool {
        let ext = fileExtension(fileName)
        return playable.contains(ext) || knownUnplayable.contains(ext)
    }

    /// Заранее известный отказ или nil, если стоит пробовать.
    public static func refusal(fileName: String) -> String? {
        let ext = fileExtension(fileName)
        // 3gp AVPlayer обычно открывает, поэтому пробуем.
        guard knownUnplayable.contains(ext), ext != "3gp" else { return nil }
        return "iPhone и iPad не открывают формат \(ext.uppercased()). Подойдут MP4, MOV и M4V."
    }

    public static func fileExtension(_ name: String) -> String {
        guard let dot = name.lastIndex(of: ".") else { return "" }
        return String(name[name.index(after: dot)...]).lowercased()
    }
}
