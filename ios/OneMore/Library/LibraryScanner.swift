import Foundation
import Photos
import PlayerCore

/// Чтение источников. Вызывается вне главного потока.
enum LibraryScanner {
    static func photoItem(_ asset: PHAsset) -> VideoItem {
        let resources = PHAssetResource.assetResources(for: asset)
        let resource = resources.first { $0.type == .video } ?? resources.first
        return VideoItem(id: "ph:" + asset.localIdentifier,
                         name: resource?.originalFilename ?? String(localized: "Видео"),
                         source: .photo(localIdentifier: asset.localIdentifier),
                         folderKey: VideoItem.photosFolderKey,
                         folderName: String(localized: "Фото"),
                         date: asset.creationDate ?? .distantPast,
                         size: 0,
                         duration: asset.duration)
    }

    static func photos() -> (items: [VideoItem], albums: [VideoFolder]) {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: .video, options: options)
        var items: [VideoItem] = []
        items.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in items.append(photoItem(asset)) }

        var albums: [VideoFolder] = []
        let onlyVideos = PHFetchOptions()
        onlyVideos.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        let collections = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil)
        collections.enumerateObjects { collection, _, _ in
            var ids: [String] = []
            PHAsset.fetchAssets(in: collection, options: onlyVideos)
                .enumerateObjects { asset, _, _ in ids.append("ph:" + asset.localIdentifier) }
            if !ids.isEmpty {
                albums.append(VideoFolder(id: "album:" + collection.localIdentifier,
                                          name: collection.localizedTitle ?? String(localized: "Альбом"),
                                          itemIDs: ids))
            }
        }
        return (items, albums)
    }

    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]

    static func fileItem(_ url: URL, folderKey: String, folderName: String) -> VideoItem? {
        guard MediaSupport.isVideo(fileName: url.lastPathComponent) else { return nil }
        let values = try? url.resourceValues(forKeys: keys)
        if values?.isRegularFile == false { return nil }
        let size = Int64(values?.fileSize ?? 0)
        return VideoItem(id: "file:\(url.lastPathComponent)|\(size)",
                         name: url.lastPathComponent,
                         source: .file(url),
                         folderKey: folderKey,
                         folderName: folderName,
                         date: values?.contentModificationDate ?? .distantPast,
                         size: size,
                         duration: 0)
    }

    /// Все видео в папке и вложенных папках.
    static func folder(_ root: URL, name: String) -> [VideoItem] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let rootDepth = root.standardizedFileURL.pathComponents.count
        var items: [VideoItem] = []
        for case let url as URL in enumerator {
            let parent = url.deletingLastPathComponent().standardizedFileURL.pathComponents
            let relative = parent.dropFirst(rootDepth).joined(separator: "/")
            let key = "dir:" + (relative.isEmpty ? name : name + "/" + relative)
            let folderName = relative.isEmpty ? name : url.deletingLastPathComponent().lastPathComponent
            if let item = fileItem(url, folderKey: key, folderName: folderName) {
                items.append(item)
            }
        }
        return items
    }
}
