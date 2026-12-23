import AVFoundation
import UIKit

/// Кадры видео с кешем. Для карты фильма и «Напомнить, что было».
@MainActor
final class FrameProvider {
    private let generator: AVAssetImageGenerator?
    /// Для mpv: кадры берёт отдельный экземпляр, по одному.
    private var file: URL?
    private var side: CGFloat = 320
    /// Растёт при cancel(): кадры, которые ещё ждут очереди, не берутся.
    private let cancels = Counter()
    private static let offline = DispatchQueue(label: "app.onemore.mpv-frames", qos: .userInitiated)
    private var cache: [Int: UIImage] = [:]

    convenience init(media: EngineMedia, maximumSide: CGFloat = 320) {
        switch media {
        case .asset(let asset): self.init(asset: asset, maximumSide: maximumSide)
        case .file(let url): self.init(file: url, maximumSide: maximumSide)
        }
    }

    private init(file: URL, maximumSide: CGFloat) {
        generator = nil
        self.file = file
        side = maximumSide
    }

    init(asset: AVAsset, maximumSide: CGFloat = 320, tolerance: Double = 1) {
        let generator = AVAssetImageGenerator(asset: asset)
        self.generator = generator
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maximumSide, height: maximumSide)
        let t = CMTime(seconds: tolerance, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = t
        generator.requestedTimeToleranceAfter = t
    }

    func image(at seconds: Double) async -> UIImage? {
        let key = Int(seconds * 10)
        if let cached = cache[key] { return cached }
        if Task.isCancelled { return nil }
        let image: UIImage
        if let generator {
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            guard let result = try? await generator.image(at: time) else { return nil }
            image = UIImage(cgImage: result.image)
        } else {
            guard let file else { return nil }
            let cancels = cancels, ticket = cancels.value
            let width = Int(side), height = Int(side * 9 / 16)
            let frame: CGImage? = await withCheckedContinuation { done in
                Self.offline.async {
                    var found: CGImage?
                    guard cancels.value == ticket else { return done.resume(returning: found) }
                    MPVOffline.frames(url: file, count: 1, width: width, height: height, times: [seconds]) { _, image, _ in
                        found = image
                        return false
                    }
                    done.resume(returning: found)
                }
            }
            guard let frame else { return nil }
            image = UIImage(cgImage: frame)
        }
        cache[key] = image
        return image
    }

    func cancel() {
        cancels.add(1)
        generator?.cancelAllCGImageGeneration()
    }

    /// Точный кадр в полном размере для снимка.
    static func fullFrame(media: EngineMedia, at seconds: Double) async throws -> UIImage {
        switch media {
        case .asset(let asset): return try await fullFrame(asset: asset, at: seconds)
        case .file(let url):
            let image = await Task.detached { MPVOffline.fullFrame(url: url, at: seconds) }.value
            guard let image else {
                throw ExportFailure(message: String(localized: "Не получилось сохранить кадр"))
            }
            return UIImage(cgImage: image)
        }
    }

    static func fullFrame(asset: AVAsset, at seconds: Double) async throws -> UIImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let result = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
        return UIImage(cgImage: result.image)
    }
}
