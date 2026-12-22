import Foundation

/// Сравнение имён «по-человечески»: 2 раньше 10, регистр не важен.
public enum NaturalOrder {
    public static func less(_ a: String, _ b: String) -> Bool {
        compare(a, b) < 0
    }

    public static func compare(_ a: String, _ b: String) -> Int {
        let x = Array(a.lowercased().replacingOccurrences(of: "ё", with: "е").unicodeScalars)
        let y = Array(b.lowercased().replacingOccurrences(of: "ё", with: "е").unicodeScalars)
        var i = 0, j = 0
        while i < x.count && j < y.count {
            if isDigit(x[i]) && isDigit(y[j]) {
                let n = digits(x, &i), m = digits(y, &j)
                if n.count != m.count { return n.count < m.count ? -1 : 1 }
                for (p, q) in zip(n, m) where p != q { return p.value < q.value ? -1 : 1 }
            } else {
                if x[i] != y[j] { return x[i].value < y[j].value ? -1 : 1 }
                i += 1
                j += 1
            }
        }
        if x.count - i == y.count - j {
            return a == b ? 0 : (a < b ? -1 : 1)
        }
        return x.count - i < y.count - j ? -1 : 1
    }

    private static func isDigit(_ s: Unicode.Scalar) -> Bool { s >= "0" && s <= "9" }

    /// Цифры числа без ведущих нулей.
    private static func digits(_ s: [Unicode.Scalar], _ i: inout Int) -> [Unicode.Scalar] {
        var out: [Unicode.Scalar] = []
        while i < s.count && isDigit(s[i]) {
            if !(out.isEmpty && s[i] == "0") { out.append(s[i]) }
            i += 1
        }
        return out
    }
}

/// Номер серии в имени файла.
public struct EpisodeKey: Equatable, Sendable {
    /// Общая часть названия сериала.
    public var series: String
    public var season: Int
    public var episode: Int
}

public enum Episodes {
    /// Разрешение, кодеки, звук и год не являются номером серии.
    private static let noise: [String] = [
        #"(?<![\p{L}\p{N}])(2160|1440|1080|720|576|480|360)[pi](?![\p{L}\p{N}])"#,
        #"(?<![\p{L}\p{N}])[48]k(?![\p{L}\p{N}])"#,
        #"(?<![\p{L}\p{N}])[xh][ .]?26[45](?![\p{N}])"#,
        #"(?<![\p{L}\p{N}])(8|10)[ -]?bit(?![\p{L}])"#,
        #"(?<![\p{L}\p{N}])(ddp?|aac|ac3|eac3|dts)[ .]?[257][ .][01](?![\p{N}])"#,
        #"(?<![\p{L}\p{N}])(ac3|mp4|hevc|av1)(?![\p{L}\p{N}])"#,
        #"(?<![\p{N}])(19|20)\d\d(?![\p{N}])"#
    ]

    /// Раскладка звука без кодека («5.1»). «Лекция 2.0, 2.1» это номера, поэтому
    /// выбрасывается только тогда, когда в имени есть ещё какое-то число.
    private static let bareChannels = #"(?<![\p{L}\p{N}])[257]\.[01](?![\p{N}])"#

    /// Явные пометки номера. Всё до пометки считается названием сериала.
    private static let markers: [(pattern: String, season: Int, episode: Int)] = [
        (#"(?<![\p{L}])s(\d{1,2})[ ._-]?e(\d{1,4})(?![\p{N}])"#, 1, 2),
        (#"(?<![\p{L}\p{N}])(\d{1,2})x(\d{2,3})(?![\p{L}\p{N}])"#, 1, 2),
        (#"(?<![\p{N}])(\d{1,4})[ ._-]*(?:серия|эпизод|выпуск)(?![\p{L}])"#, 0, 1),
        (#"(?<![\p{L}])(?:серия|эпизод|выпуск|episode|ep)[ ._#№-]*(\d{1,4})(?![\p{N}])"#, 0, 1),
        (#"^(\d{1,4})(?=$|[ ]*[-._)]+[ ]*(?![\p{N}]))"#, 0, 1)
    ]

    /// Имена с камеры и записи экрана различаются номером, но это не серии.
    private static let cameraPrefixes = ["img", "vid", "mov", "pxl", "dsc", "dscn", "video", "trim", "rpreplay", "screenrecording"]

    /// Четырёхзначные номера есть и у камер, о которых выше речи нет.
    private static let counterPrefixes = cameraPrefixes + ["mvi", "dji", "gopr", "dscf", "mvimg", "cimg", "sam", "hpim", "pict"]

    public static func parse(_ fileName: String) -> EpisodeKey? {
        var name = fileName.lowercased().replacingOccurrences(of: "ё", with: "е")
        if let dot = name.lastIndex(of: "."), name.distance(from: dot, to: name.endIndex) <= 5 {
            name = String(name[..<dot])
        }
        for pattern in noise { name = replace(pattern, in: name, with: " ") }
        let withoutChannels = replace(bareChannels, in: name, with: " ")
        if withoutChannels.contains(where: \.isNumber) { name = withoutChannels }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " ._-[]()"))

        for marker in markers {
            guard let found = match(marker.pattern, in: name) else { continue }
            let season = marker.season == 0 ? 0 : Int(found.groups[marker.season - 1]) ?? 0
            guard let episode = Int(found.groups[marker.episode - 1]) else { continue }
            return EpisodeKey(series: clean(String(name[..<found.range.lowerBound])), season: season, episode: episode)
        }

        // Просто номер в имени: «Название 03», «Название - 3 (озвучка)».
        // Четыре цифры это номер серии («One Piece 1000»), только если они стоят отдельно
        // и не начинаются с нуля: «WA0001», «IMG_E1234» это счётчики камеры.
        guard let found = lastMatch(#"(?<![\p{N}])(\d{1,3}|(?<![\p{L}])[1-9]\d{3})(?![\p{N}])"#, in: name),
              let episode = Int(found.groups[0]) else { return nil }
        let prefix = clean(String(name[..<found.range.lowerBound]))
        if cameraPrefixes.contains(prefix) { return nil }
        if found.groups[0].count == 4,
           let first = prefix.split(separator: " ").first, counterPrefixes.contains(String(first)) { return nil }
        let suffix = clean(String(name[found.range.upperBound...]))
        return EpisodeKey(series: prefix + "#" + suffix, season: 0, episode: episode)
    }

    /// Номера имён из того же сериала по порядку серий или nil, если это не сериал.
    public static func series(containing index: Int, names: [String]) -> [Int]? {
        guard names.indices.contains(index), let own = parse(names[index]) else { return nil }
        let keys = names.map { parse($0) }
        let members = names.indices.filter { keys[$0]?.series == own.series }
        let numbers = Set(members.map { "\(keys[$0]!.season)/\(keys[$0]!.episode)" })
        guard numbers.count >= 2 else { return nil }
        return members.sorted { a, b in
            let x = keys[a]!, y = keys[b]!
            if x.season != y.season { return x.season < y.season }
            if x.episode != y.episode { return x.episode < y.episode }
            return NaturalOrder.less(names[a], names[b])
        }
    }

    private static func clean(_ s: String) -> String {
        s.components(separatedBy: CharacterSet(charactersIn: " ._-[]()"))
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern)
    }

    private static func replace(_ pattern: String, in text: String, with replacement: String) -> String {
        guard let re = regex(pattern) else { return text }
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: replacement)
    }

    private struct Found {
        var range: Range<String.Index>
        var groups: [String]
    }

    private static func found(_ m: NSTextCheckingResult, in text: String) -> Found? {
        guard let range = Range(m.range, in: text) else { return nil }
        var groups: [String] = []
        for i in 1..<m.numberOfRanges {
            groups.append(Range(m.range(at: i), in: text).map { String(text[$0]) } ?? "")
        }
        return Found(range: range, groups: groups)
    }

    private static func match(_ pattern: String, in text: String) -> Found? {
        guard let re = regex(pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return found(m, in: text)
    }

    private static func lastMatch(_ pattern: String, in text: String) -> Found? {
        guard let re = regex(pattern),
              let m = re.matches(in: text, range: NSRange(text.startIndex..., in: text)).last else { return nil }
        return found(m, in: text)
    }
}

public struct QueueItem: Equatable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Что идёт до и после текущего видео.
public struct PlayQueue: Equatable, Sendable {
    public var previous: String?
    public var next: String?
    /// Серии: порядок по номеру, переход с отсчётом. Иначе порядок списка без отсчёта.
    public var isSeries: Bool

    /// `items` это видео той же папки в текущем порядке списка.
    public static func around(_ id: String, in items: [QueueItem]) -> PlayQueue {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return PlayQueue(previous: nil, next: nil, isSeries: false)
        }
        var order = Array(items.indices)
        var isSeries = false
        if let series = Episodes.series(containing: index, names: items.map(\.name)) {
            order = series
            isSeries = true
        }
        let at = order.firstIndex(of: index) ?? 0
        return PlayQueue(previous: at > 0 ? items[order[at - 1]].id : nil,
                         next: at + 1 < order.count ? items[order[at + 1]].id : nil,
                         isSeries: isSeries)
    }
}

/// Остановиться после трёх автопереходов подряд без касаний.
public struct AutoAdvance: Equatable, Sendable {
    public static let limit = 3
    public static let countdownSeconds = 5
    public private(set) var streak = 0

    public init() {}

    public var allowsCountdown: Bool { streak < Self.limit }

    public mutating func advancedAutomatically() { streak += 1 }
    public mutating func userTouched() { streak = 0 }
}

public enum LibrarySort: String, Codable, CaseIterable, Sendable {
    case date, name, size, duration

    public struct Entry: Equatable, Sendable {
        public var name: String
        public var date: Date
        public var size: Int64
        public var duration: Double

        public init(name: String, date: Date, size: Int64, duration: Double) {
            self.name = name
            self.date = date
            self.size = size
            self.duration = duration
        }
    }

    /// Дата, размер и длительность по убыванию, имя по алфавиту.
    public func less(_ a: Entry, _ b: Entry) -> Bool {
        switch self {
        case .date: if a.date != b.date { return a.date > b.date }
        case .size: if a.size != b.size { return a.size > b.size }
        case .duration: if a.duration != b.duration { return a.duration > b.duration }
        case .name: break
        }
        return NaturalOrder.less(a.name, b.name)
    }
}
