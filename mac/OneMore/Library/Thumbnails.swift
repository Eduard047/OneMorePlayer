import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Картинка и длина для карточки: не больше двух разборов сразу, готовое лежит на диске.
@MainActor
final class Thumbnails: ObservableObject {
    struct Info {
        var image: CGImage?
        var duration: Double
    }

    @Published private(set) var ready: [String: Info] = [:]
    private var queued: Set<String> = []
    private let folder: URL
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility
        return queue
    }()

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Пока идёт фильм, миниатюры ждут.
    func pause(_ on: Bool) { queue.isSuspended = on }

    nonisolated static func key(_ item: LibraryItem) -> String {
        // FNV-1a: имя файла кэша не должно меняться от запуска к запуску.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in "\(item.id)|\(item.size)|\(item.date.timeIntervalSince1970)".utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }

    func info(_ item: LibraryItem) -> Info? { ready[Self.key(item)] }
    func duration(_ item: LibraryItem) -> Double { info(item)?.duration ?? 0 }

    func request(_ item: LibraryItem) {
        let key = Self.key(item)
        guard ready[key] == nil, !queued.contains(key) else { return }
        queued.insert(key)
        let url = item.url, folder = folder
        queue.addOperation { [weak self] in
            let info = Thumbnails.load(url, key: key, folder: folder)
            DispatchQueue.main.async {
                guard let self else { return }
                self.queued.remove(key)
                self.ready[key] = info
            }
        }
    }

    private nonisolated static func load(_ url: URL, key: String, folder: URL) -> Info {
        let jpeg = folder.appendingPathComponent(key + ".jpg"), text = folder.appendingPathComponent(key + ".txt")
        if let saved = try? String(contentsOf: text, encoding: .utf8), let duration = Double(saved) {
            let source = CGImageSourceCreateWithURL(jpeg as CFURL, nil)
            return Info(image: source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }, duration: duration)
        }
        var info = Info(image: nil, duration: 0)
        // Кадр с десятой части видео: в самом начале часто темно.
        Offline.frames(url: url, count: 5, width: 480, height: 270, first: 0, step: 5) { _, image, duration in
            info = Info(image: image, duration: duration)
            return false
        }
        if let image = info.image, let out = CGImageDestinationCreateWithURL(jpeg as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
            CGImageDestinationFinalize(out)
            try? String(info.duration).write(to: text, atomically: true, encoding: .utf8)
        }
        return info
    }
}
