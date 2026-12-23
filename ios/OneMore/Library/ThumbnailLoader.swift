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
            if SwitchingEngine.needsMPV(fileName: item.name) { return await mpvFrame(url) }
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

    /// Кадры чужих форматов берёт отдельный mpv, по одному файлу за раз: памяти мало.
    private static let mpvQueue = DispatchQueue(label: "app.onemore.mpv-thumbnails", qos: .utility)

    private nonisolated static func mpvFrame(_ url: URL) async -> UIImage? {
        await withCheckedContinuation { done in
            mpvQueue.async {
                var found: CGImage?
                MPVOffline.frames(url: url, count: 1) { _, image, _ in
                    found = image
                    return false
                }
                done.resume(returning: found.map { UIImage(cgImage: $0) })
            }
        }
    }
}
