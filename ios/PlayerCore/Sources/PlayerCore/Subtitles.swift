import Foundation

public struct SubtitleCue: Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

public enum SubtitleDecoder {
    /// UTF-8, UTF-16 с BOM, иначе windows-1251.
    public static func decode(_ data: Data) -> String {
        let bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(decoding: bytes.dropFirst(3), as: UTF8.self)
        }
        if bytes.starts(with: [0xFF, 0xFE]) { return utf16(bytes.dropFirst(2), littleEndian: true) }
        if bytes.starts(with: [0xFE, 0xFF]) { return utf16(bytes.dropFirst(2), littleEndian: false) }
        if let text = String(bytes: bytes, encoding: .utf8) { return text }
        return windows1251(bytes)
    }

    private static func utf16(_ bytes: ArraySlice<UInt8>, littleEndian: Bool) -> String {
        var units: [UInt16] = []
        units.reserveCapacity(bytes.count / 2)
        var i = bytes.startIndex
        while i + 1 < bytes.endIndex {
            let a = UInt16(bytes[i]), b = UInt16(bytes[i + 1])
            units.append(littleEndian ? (b << 8 | a) : (a << 8 | b))
            i += 2
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// Коды 0x80...0xBF кодовой страницы 1251; 0xC0...0xFF это А...я подряд.
    private static let upper: [UInt32] = [
        0x0402, 0x0403, 0x201A, 0x0453, 0x201E, 0x2026, 0x2020, 0x2021,
        0x20AC, 0x2030, 0x0409, 0x2039, 0x040A, 0x040C, 0x040B, 0x040F,
        0x0452, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
        0xFFFD, 0x2122, 0x0459, 0x203A, 0x045A, 0x045C, 0x045B, 0x045F,
        0x00A0, 0x040E, 0x045E, 0x0408, 0x00A4, 0x0490, 0x00A6, 0x00A7,
        0x0401, 0x00A9, 0x0404, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x0407,
        0x00B0, 0x00B1, 0x0406, 0x0456, 0x0491, 0x00B5, 0x00B6, 0x00B7,
        0x0451, 0x2116, 0x0454, 0x00BB, 0x0458, 0x0405, 0x0455, 0x0457
    ]

    static func windows1251(_ bytes: [UInt8]) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(bytes.count)
        for b in bytes {
            let code: UInt32
            if b < 0x80 {
                code = UInt32(b)
            } else if b >= 0xC0 {
                code = 0x0410 + UInt32(b - 0xC0)
            } else {
                code = upper[Int(b - 0x80)]
            }
            scalars.append(Unicode.Scalar(code) ?? "\u{FFFD}")
        }
        return String(scalars)
    }
}

/// Разбор SRT и WebVTT. Испорченные блоки пропускаются, остальные читаются.
public enum SubtitleParser {
    public static func parse(_ data: Data) -> [SubtitleCue] {
        parse(SubtitleDecoder.decode(data))
    }

    public static func parse(_ text: String) -> [SubtitleCue] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var cues: [SubtitleCue] = []
        var lines = normalized.components(separatedBy: "\n")[...]

        while let line = lines.popFirst() {
            guard line.contains("-->"), let times = timing(line) else { continue }
            var body: [String] = []
            while let next = lines.first {
                if next.trimmingCharacters(in: .whitespaces).isEmpty || next.contains("-->") { break }
                body.append(next)
                lines = lines.dropFirst()
            }
            // Без пустой строки между блоками номер следующего блока попадает в текст.
            if let next = lines.first, next.contains("-->"), let last = body.last,
               Int(last.trimmingCharacters(in: .whitespaces)) != nil {
                body.removeLast()
            }
            let clean = body.map(strip).filter { !$0.isEmpty }.joined(separator: "\n")
            if !clean.isEmpty && times.end > times.start {
                cues.append(SubtitleCue(start: times.start, end: times.end, text: clean))
            }
        }
        return cues.enumerated()
            .sorted { $0.element.start != $1.element.start ? $0.element.start < $1.element.start : $0.offset < $1.offset }
            .map { $0.element }
    }

    static func timing(_ line: String) -> (start: Double, end: Double)? {
        let parts = line.components(separatedBy: "-->")
        guard parts.count == 2,
              let first = parts[0].split(whereSeparator: { $0.isWhitespace }).last,
              let second = parts[1].split(whereSeparator: { $0.isWhitespace }).first,
              let start = time(String(first)), let end = time(String(second)) else { return nil }
        return (start, end)
    }

    /// «HH:MM:SS,mmm», «MM:SS.mmm».
    static func time(_ raw: String) -> Double? {
        let parts = raw.replacingOccurrences(of: ",", with: ".").split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var total = 0.0
        for (i, part) in parts.enumerated() {
            let isSeconds = i == parts.count - 1
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && ($0.isNumber || (isSeconds && $0 == ".")) }),
                  let v = Double(part), v >= 0 else { return nil }
            // Минуты и секунды меньше 60; часы любые.
            if i > 0 || parts.count == 2, v >= 60 { return nil }
            total = total * 60 + v
        }
        return total
    }

    static func strip(_ line: String) -> String {
        var out = ""
        var closing: Character?
        for ch in line {
            if let end = closing {
                if ch == end { closing = nil }
                continue
            }
            if ch == "<" { closing = ">"; continue }
            if ch == "{" { closing = "}"; continue }
            out.append(ch)
        }
        let entities = [("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&lrm;", ""), ("&rlm;", ""), ("&amp;", "&")]
        for (from, to) in entities { out = out.replacingOccurrences(of: from, with: to) }
        return out.trimmingCharacters(in: .whitespaces)
    }
}

/// Реплики внешних субтитров на шкале видео с учётом сдвига.
public struct SubtitleTimeline: Equatable, Sendable {
    public let cues: [SubtitleCue]
    /// Положительный сдвиг: субтитры позже.
    public var offset: Double

    public init(cues: [SubtitleCue], offset: Double = 0) {
        self.cues = cues
        self.offset = offset
    }

    public var isEmpty: Bool { cues.isEmpty }

    public func start(of index: Int) -> Double { max(0, cues[index].start + offset) }
    public func end(of index: Int) -> Double { max(0, cues[index].end + offset) }

    /// Текст на экране в этот момент (несколько реплик вместе, если накладываются).
    public func text(at position: Double) -> String? {
        let t = position - offset
        let active = cues.filter { $0.start <= t && t < $0.end }
        return active.isEmpty ? nil : active.map(\.text).joined(separator: "\n")
    }

    /// Последняя реплика, начавшаяся не позже `position`.
    public func lastIndex(startingBefore position: Double) -> Int? {
        let t = position - offset
        var low = 0, high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if cues[mid].start <= t { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : low - 1
    }

    /// Номера реплик, где встречается запрос. Регистр и «ё» не важны.
    public func search(_ query: String) -> [Int] {
        let needle = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        if needle.isEmpty { return Array(cues.indices) }
        return cues.indices.filter { Self.fold(cues[$0].text).contains(needle) }
    }

    static func fold(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
