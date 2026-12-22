import Foundation

/// Файл узнаётся по содержимому: размер и хеш первых и последних 64 КБ.
/// Видео из «Фото» это не нужно: его постоянный идентификатор даёт PhotoKit.
public enum ContentKey {
    public static let chunk = 64 * 1024

    public static func make(size: Int64, head: Data, tail: Data) -> String {
        let hash = fnv1a(tail, seed: fnv1a(head))
        let hex = String(hash, radix: 16)
        return "c:\(size):" + String(repeating: "0", count: 16 - hex.count) + hex
    }

    /// Размер файла из ключа. nil: это не ключ содержимого.
    public static func size(of key: String) -> Int64? {
        let parts = key.split(separator: ":")
        guard parts.count == 3, parts[0] == "c" else { return nil }
        return Int64(parts[1])
    }

    /// Читает начало и конец файла. nil: файл пуст или не читается.
    public static func read(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        do {
            let size = try handle.seekToEnd()
            guard size > 0 else { return nil }
            let length = Int(min(size, UInt64(chunk)))
            try handle.seek(toOffset: 0)
            let head = try handle.read(upToCount: length) ?? Data()
            try handle.seek(toOffset: size - UInt64(length))
            let tail = try handle.read(upToCount: length) ?? Data()
            guard head.count == length, tail.count == length else { return nil }
            return make(size: Int64(size), head: head, tail: tail)
        } catch {
            return nil
        }
    }

    /// FNV-1a, 64 бита. Защита от случайных совпадений, не от подделки.
    static func fnv1a(_ data: Data, seed: UInt64 = 0xcbf2_9ce4_8422_2325) -> UInt64 {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> UInt64 in
            var hash = seed
            for byte in bytes {
                hash ^= UInt64(byte)
                hash &*= 0x0000_0100_0000_01b3
            }
            return hash
        }
    }
}

/// Бережёт сохранённое место, пока продолжение ещё в пути: ничего не пишется, пока плеер
/// не побывал там, куда его отправили, или пользователь сам не ушёл в другое место.
public struct ResumeGate: Equatable, Sendable {
    public static let tolerance = 5.0

    private var target: Double
    public private(set) var isOpen: Bool

    public init(target: Double = 0) {
        self.target = target
        isOpen = target <= 0
    }

    /// Только настоящее место плеера, не то, куда перемотка ещё не дошла.
    public mutating func observe(_ position: Double) {
        if position >= target - Self.tolerance { isOpen = true }
    }

    public mutating func userMoved() {
        isOpen = true
    }
}
