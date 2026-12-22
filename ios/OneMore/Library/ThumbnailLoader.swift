import AVFoundation
import Photos
import UIKit
import PlayerCore

@MainActor
final class ThumbnailLoader {
    static let shared = ThumbnailLoader()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 300
    }

    func thumbnail(for item: VideoItem) async -> UIImage? {
        if let cached = cache.object(forKey: item.id as NSString) { return cached }
        let image = await Self.load(item)
        if let image { cache.setObject(image, forKey: item.id as NSString) }
        return image
    }

    private nonisolated static func load(_ item: VideoItem) async -> UIImage? {
        if Task.isCancelled { return nil }
        switch item.source {
        case .photo(let identifier):
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
                return nil
            }
            let options = PHImageRequestOptions()
            // При highQualityFormat обработчик вызывается ровно один раз.
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = false
            return await withCheckedContinuation { continuation in
                PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 480, height: 270),
                                                      contentMode: .aspectFill, options: options) { image, _ in
                    continuation.resume(returning: image)
                }
            }
        case .file(let url):
            guard MediaSupport.refusal(fileName: item.name) == nil else { return nil }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 480)
            generator.requestedTimeToleranceBefore = .positiveInfinity
            generator.requestedTimeToleranceAfter = .positiveInfinity
            let time = CMTime(seconds: 2, preferredTimescale: 600)
            guard let result = try? await generator.image(at: time) else { return nil }
            return UIImage(cgImage: result.image)
        }
    }
}
