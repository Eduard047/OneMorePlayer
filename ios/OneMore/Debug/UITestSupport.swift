import Foundation

/// Крючки для UI-тестов. В сборке Release всегда выключены, образец видео туда не кладётся.
enum UITestSupport {
    static var useSample: Bool { flag("-uiTestSample") }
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

    static func storeURL() -> URL {
        if useSample {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("uitest-watch.json")
            try? FileManager.default.removeItem(at: url)
            return url
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("watch.json")
    }

    static func sampleItems() -> [VideoItem] {
        guard useSample, let url = Bundle.main.url(forResource: "sample", withExtension: "mp4") else { return [] }
        return [VideoItem(id: "uitest-sample", name: "sample.mp4", source: .file(url),
                          folderKey: "uitest", folderName: String(localized: "Образец"), date: Date(), size: 0, duration: 0)]
    }
}
