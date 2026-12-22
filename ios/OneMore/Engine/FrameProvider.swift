import AVFoundation
import UIKit

/// Кадры видео с кешем. Для карты фильма и «Напомнить, что было».
@MainActor
final class FrameProvider {
    private let generator: AVAssetImageGenerator
    private var cache: [Int: UIImage] = [:]

    init(asset: AVAsset, maximumSide: CGFloat = 320, tolerance: Double = 1) {
        generator = AVAssetImageGenerator(asset: asset)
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
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        guard let result = try? await generator.image(at: time) else { return nil }
        let image = UIImage(cgImage: result.image)
        cache[key] = image
        return image
    }

    func cancel() {
        generator.cancelAllCGImageGeneration()
    }

    /// Точный кадр в полном размере для снимка.
    static func fullFrame(asset: AVAsset, at seconds: Double) async throws -> UIImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let result = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
        return UIImage(cgImage: result.image)
    }
}
