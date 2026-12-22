import Foundation

/// Что пользователь выбрал рукой для видео одной папки. nil: не выбирал.
public struct FolderMemory: Codable, Equatable, Sendable {
    public var audioLanguage: String?
    public var audioName: String?
    public var subtitlesOn: Bool?
    /// Выбранная встроенная дорожка. Обе nil: субтитры из файла.
    public var subtitleLanguage: String?
    public var subtitleName: String?
    public var subtitleShift: Double?
    public var speed: Double?
    /// 1: вписать.
    public var zoomScale: Double?
    /// «Заполнить»: увеличение считается заново под каждое видео и экран.
    public var zoomFill: Bool?

    public init() {}

    /// Есть ли смысл искать такую же встроенную дорожку.
    public var wantsEmbeddedSubtitles: Bool {
        subtitlesOn == true && (subtitleLanguage != nil || subtitleName != nil)
    }
}

/// «Та же» дорожка в другой серии: номера у файлов разные, названия обычно те же.
public enum TrackMatch {
    public struct Candidate: Equatable, Sendable {
        public var id: Int
        public var language: String?
        public var name: String?

        public init(id: Int, language: String?, name: String?) {
            self.id = id
            self.language = language
            self.name = name
        }
    }

    public static func best(_ tracks: [Candidate], language: String?, name: String?) -> Int? {
        func sameName(_ c: Candidate) -> Bool { same(c.name, name) }
        func sameLanguage(_ c: Candidate) -> Bool { same(c.language, language) }
        let found = tracks.first { sameName($0) && sameLanguage($0) }
            ?? tracks.first(where: sameName)
            ?? tracks.first(where: sameLanguage)
        return found?.id
    }

    private static func same(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b, !b.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return a.lowercased() == b.lowercased()
    }
}

/// Какой файл субтитров относится к видео.
public enum SubtitleMatch {
    private static let extensions = ["srt", "vtt"]
    /// Как люди помечают язык в имени файла. Для остальных языков хватает двухбуквенного кода.
    private static let spellings: [String: Set<String>] = [
        "ru": ["ru", "rus", "russian", "рус", "русский", "русские"],
        "en": ["en", "eng", "english", "англ", "английские"],
        "uk": ["uk", "ukr", "ua", "ukrainian", "укр", "українська", "українські", "украинские"],
    ]
    private static let known: Set<String> = spellings.values.reduce(into: Set<String>()) { $0.formUnion($1) }.union([
        "en", "eng", "english", "англ", "английские", "forced", "full", "sdh", "cc", "sub", "subs",
        "форс", "форсированные", "полные", "de", "ger", "fr", "fre", "es", "spa", "uk", "ukr",
    ])
    private static let folders: Set<String> = ["subs", "sub", "subtitles", "субтитры"]
    /// Больше этого это не субтитры.
    public static let maximumBytes = 5 * 1024 * 1024

    public static func isSubtitleFolder(_ name: String) -> Bool {
        folders.contains(fold(name))
    }

    /// Номер лучшего файла для `video`, или nil. Имя должно совпадать с именем видео,
    /// дальше может идти только пометка языка. `nested`: файл лежит в папке субтитров.
    /// `language`: двухбуквенный код языка, субтитры на котором важнее.
    public static func pick(video: String, files: [(name: String, nested: Bool)], language wanted: String = "ru") -> Int? {
        let preferred = spellings[wanted] ?? [wanted]
        let base = fold(stem(video))
        guard !base.isEmpty else { return nil }
        var best: (index: Int, rank: [Int], name: String)?
        for (index, file) in files.enumerated() {
            let ext = MediaSupport.fileExtension(file.name)
            guard let order = extensions.firstIndex(of: ext) else { continue }
            let name = fold(stem(file.name))
            guard name.hasPrefix(base), let words = marks(String(name.dropFirst(base.count))) else { continue }
            let language = words.contains(where: preferred.contains) ? 0 : words.isEmpty ? 1 : 2
            let forced = words.contains { $0.hasPrefix("forced") || $0.hasPrefix("форс") } ? 1 : 0
            let rank = [forced, words.isEmpty ? 0 : 1, language, file.nested ? 1 : 0, order]
            if let current = best,
               !(rank.lexicographicallyPrecedes(current.rank)
                 || (rank == current.rank && NaturalOrder.less(file.name, current.name))) {
                continue
            }
            best = (index, rank, file.name)
        }
        return best?.index
    }

    /// Ищет рядом с видео и в папке субтитров рядом с ним. Если к папке нет доступа
    /// (добавлен только один файл), список не читается и находится nil.
    public static func find(for video: URL, language: String = "ru") -> URL? {
        let manager = FileManager.default
        let folder = video.deletingLastPathComponent()
        guard let names = try? manager.contentsOfDirectory(atPath: folder.path) else { return nil }
        var files: [(name: String, nested: Bool)] = []
        var urls: [URL] = []
        for name in names where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            if isSubtitleFolder(name) {
                for inner in (try? manager.contentsOfDirectory(atPath: url.path)) ?? [] where !inner.hasPrefix(".") {
                    files.append((inner, true))
                    urls.append(url.appendingPathComponent(inner))
                }
            } else {
                files.append((name, false))
                urls.append(url)
            }
        }
        return pick(video: video.lastPathComponent, files: files, language: language).map { urls[$0] }
    }

    private static func stem(_ name: String) -> String {
        guard let dot = name.lastIndex(of: ".") else { return name }
        return String(name[..<dot])
    }

    /// Слова хвоста вроде «.rus.forced». nil: это похоже на часть другого названия.
    private static func marks(_ suffix: String) -> [String]? {
        guard let first = suffix.first else { return [] }
        let separators: Set<Character> = [".", "_", "-", "[", "]", "(", ")", " "]
        guard separators.contains(first) else { return nil }
        let words = suffix.split(whereSeparator: { separators.contains($0) }).map(String.init)
        let fine = words.allSatisfy { word in
            known.contains(word) || (first == "." && (2...3).contains(word.count) && word.allSatisfy(\.isLetter))
        }
        return fine ? words : nil
    }

    private static func fold(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "ё", with: "е")
    }
}
