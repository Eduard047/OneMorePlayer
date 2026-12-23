import AVFoundation
import Photos
import UIKit

struct ExportFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// «Вырезать момент»: без перекодирования.
enum ClipExporter {
    /// Сколько байт займёт отрезок, если столько не помещается; nil, когда место есть.
    /// Отрезок не перекодируется, поэтому его доля от файла известна заранее.
    static func shortage(fileSize: Int64, part: Double, free: Int64) -> Int64? {
        let need = Int64(Double(fileSize) * min(max(part, 0), 1) * 1.1) + 20_000_000
        return need > free ? need : nil
    }

    private static func checkSpace(_ media: EngineMedia, seconds: Double) async throws {
        let file: URL?
        var length = 0.0
        switch media {
        case .asset(let asset):
            file = (asset as? AVURLAsset)?.url
            length = (try? await asset.load(.duration).seconds) ?? 0
        case .file(let url):
            file = url
            length = await Task.detached { ClipRemux.duration(url) }.value ?? 0
        }
        guard length > 0, let size = file.flatMap({ try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }),
              let free = try? FileManager.default.temporaryDirectory
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
              free > 0,
              let need = shortage(fileSize: Int64(size), part: seconds / length, free: free) else { return }
        let text = need.formatted(.byteCount(style: .file).locale(AppLanguage.locale))
        throw ExportFailure(message: String(localized: "Не хватает места: отрезку нужно \(text)."))
    }

    static func export(_ media: EngineMedia, from start: Double, to end: Double, name: String,
                       audioTrack: Int32?) async throws -> URL {
        try await checkSpace(media, seconds: end - start)
        switch media {
        case .asset(let asset):
            return try await export(asset, from: start, to: end, name: name, audioTrack: audioTrack)
        case .file(let source):
            let ext = ClipRemux.fitsMP4(source) ? "mp4" : "mkv"
            let base = (name as NSString).deletingPathExtension
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(base) \(Int(start))-\(Int(end)).\(ext)")
            try? FileManager.default.removeItem(at: output)
            do {
                try await Task.detached { try ClipRemux.export(source: source, from: start, to: end, output: output) }.value
            } catch {
                throw ExportFailure(message: String(localized: "Не получилось вырезать этот отрезок"))
            }
            return output
        }
    }

    /// `audioTrack`: дорожек несколько и слушали эту, в клип идёт только она.
    static func export(_ asset: AVAsset, from: Double, to: Double, name: String,
                       audioTrack: Int32? = nil) async throws -> URL {
        let range = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600),
                                end: CMTime(seconds: to, preferredTimescale: 600))
        var source = asset
        if let audioTrack { source = try await onlyAudio(audioTrack, of: asset, range: range) }
        guard let session = AVAssetExportSession(asset: source, presetName: AVAssetExportPresetPassthrough) else {
            throw ExportFailure(message: String(localized: "Это видео нельзя вырезать без перекодирования."))
        }
        let type: AVFileType = session.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
        let base = (name as NSString).deletingPathExtension
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(String(localized: "\(base) фрагмент \(Int(from))-\(Int(to))"))
            .appendingPathExtension(type == .mp4 ? "mp4" : "mov")
        try? FileManager.default.removeItem(at: url)
        session.outputURL = url
        session.outputFileType = type
        // Составное видео уже обрезано.
        if audioTrack == nil { session.timeRange = range }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        guard session.status == .completed else {
            throw ExportFailure(message: String(localized: "Не получилось вырезать: кодек этого видео не поддерживается."))
        }
        return url
    }

    /// Картинка и одна звуковая дорожка из отрезка, без перекодирования.
    private static func onlyAudio(_ id: Int32, of asset: AVAsset, range: CMTimeRange) async throws -> AVAsset {
        let composition = AVMutableComposition()
        let videos = try await asset.loadTracks(withMediaType: .video)
        let audios = try await asset.loadTracks(withMediaType: .audio)
        guard let video = videos.first, let audio = audios.first(where: { $0.trackID == id }),
              let videoCopy = composition.addMutableTrack(withMediaType: .video,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioCopy = composition.addMutableTrack(withMediaType: .audio,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ExportFailure(message: String(localized: "Не получилось взять в фрагмент выбранную звуковую дорожку."))
        }
        try videoCopy.insertTimeRange(range, of: video, at: .zero)
        videoCopy.preferredTransform = try await video.load(.preferredTransform)
        // Звук может кончаться раньше картинки.
        let sound = range.intersection(try await audio.load(.timeRange))
        try audioCopy.insertTimeRange(sound, of: audio, at: sound.start - range.start)
        return composition
    }
}

/// Сохранение в «Фото» с доступом только на добавление.
enum PhotoSaver {
    private static func authorize() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw ExportFailure(message: String(localized: "Нет доступа к «Фото». Разрешите его в Настройках."))
        }
    }

    static func save(image: UIImage) async throws {
        try await authorize()
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }

    static func save(video url: URL) async throws {
        try await authorize()
        try await PHPhotoLibrary.shared().performChanges {
            _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}
