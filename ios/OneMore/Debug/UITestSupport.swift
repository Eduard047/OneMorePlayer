import Foundation
import PlayerCore

/// Крючки для UI-тестов. В сборке Release всегда выключены, образец видео туда не кладётся.
enum UITestSupport {
    static var useSample: Bool { flag("-uiTestSample") || storeShoot }
    /// Съёмка снимков для магазина (StoreScreenshots): только симулятор, потому что «Документы» заменяются.
    static var storeShoot: Bool {
        #if targetEnvironment(simulator)
        return flag("-storeShoot")
        #else
        return false
        #endif
    }
    static var startPaused: Bool { flag("-uiTestPaused") }

    private static func flag(_ name: String) -> Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(name)
        #else
        return false
        #endif
    }

    /// В тестах настройки и память о просмотре каждый раз чистые.
    static func defaults() -> UserDefaults {
        guard useSample, let suite = UserDefaults(suiteName: "uitest") else { return .standard }
        suite.removePersistentDomain(forName: "uitest")
        return suite
    }

    @MainActor
    static func storeURL() -> URL {
        #if DEBUG
        if storeShoot { return prepareStoreShoot() }
        #endif
        if useSample {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-watch.json")
            try? FileManager.default.removeItem(at: url)
            return url
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("watch.json")
    }

    static func sampleItems() -> [VideoItem] {
        guard useSample, !storeShoot, let url = Bundle.main.url(forResource: "sample", withExtension: "mp4") else { return [] }
        return [VideoItem(id: "uitest-sample", name: "sample.mp4", source: .file(url),
                          folderKey: "uitest", folderName: String(localized: "Образец"), date: Date(), size: 0, duration: 0)]
    }

    #if DEBUG
    /// Кладёт в «Документы» только файлы из STORE_MEDIA (путь на Mac) и заполняет память о просмотре:
    /// прогресс, две закладки, свои субтитры к фильму. `-storePosition` задаёт место в фильме.
    @MainActor
    private static func prepareStoreShoot() -> URL {
        let files = FileManager.default
        let documents = files.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = files.temporaryDirectory.appendingPathComponent("store-watch.json")
        try? files.removeItem(at: url)
        guard let path = ProcessInfo.processInfo.environment["STORE_MEDIA"] else { return url }
        let media = URL(fileURLWithPath: path)
        for old in (try? files.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? [] {
            try? files.removeItem(at: old)
        }
        let store = WatchStore(url: url)
        for hint in ["replay", "guide", "sleep", "lock", "night", "silence", "intro", "lines", "clip", "recap"] {
            store.markHint(hint)
        }
        let position = UserDefaults.standard.double(forKey: "storePosition")
        var age = 0.0
        /// Порядок в STORE_MEDIA/progress.txt: «путь позиция длительность», свежие сверху.
        let progress = (try? String(contentsOf: media.appendingPathComponent("progress.txt"), encoding: .utf8)) ?? ""
        for name in (try? files.contentsOfDirectory(atPath: path)) ?? [] where name != "progress.txt" && !name.hasSuffix(".srt") {
            try? files.copyItem(at: media.appendingPathComponent(name), to: documents.appendingPathComponent(name))
        }
        for line in progress.split(separator: "\n") {
            let parts = line.split(separator: "|").map(String.init)
            guard parts.count == 3, var saved = Double(parts[1]), let duration = Double(parts[2]) else { continue }
            let file = documents.appendingPathComponent(parts[0])
            guard let size = (try? files.attributesOfItem(atPath: file.path))?[.size] as? Int64 else { continue }
            age += 60
            let chosen = UserDefaults.standard.string(forKey: "storeVideo") ?? "Big Buck Bunny.mp4"
            if file.lastPathComponent == chosen && position > 0 { saved = position }
            store.update("file:\(file.lastPathComponent)|\(size)") {
                $0.position = saved
                $0.duration = duration
                $0.watched = saved >= duration
                $0.lastOpened = Date(timeIntervalSinceNow: -age)
                if file.lastPathComponent == "Big Buck Bunny.mp4" {
                    $0.bookmarks = [65, 185]
                    $0.subtitleFile = "store.srt"
                }
            }
        }
        let subtitles = PlayerModel.subtitleDirectory
        try? files.createDirectory(at: subtitles, withIntermediateDirectories: true)
        let target = subtitles.appendingPathComponent("store.srt")
        try? files.removeItem(at: target)
        try? files.copyItem(at: media.appendingPathComponent("Big Buck Bunny.srt"), to: target)
        store.save()
        return url
    }
    #endif
}
