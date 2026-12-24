import XCTest
import PlayerCore
@testable import OneMoreMac

/// Песочница без песочницы: поведение включается флагом, а закрытую папку изображают права 0300.
@MainActor
final class AccessTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var defaults = UserDefaults.standard

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "onemore-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        self.folder = folder
        self.defaults = defaults
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
    }

    private func file(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data([0]).write(to: url)
        return url
    }

    private func close(_ closed: Bool = true) throws {
        try FileManager.default.setAttributes([.posixPermissions: closed ? 0o300 : 0o700], ofItemAtPath: folder.path)
    }

    private func access(_ sandboxed: Bool = true) -> FileAccess { FileAccess(defaults: defaults, sandboxed: sandboxed) }

    func testOutsideSandboxNothingIsOfferedOrKept() throws {
        let video = try file("a.mp4"), subtitle = try file("a.srt")
        try close()
        let outside = access(false)
        XCTAssertFalse(outside.shouldOffer(for: video))
        outside.remember(subtitle: subtitle, for: video)
        XCTAssertNil(outside.subtitle(for: video))
        var root = LibraryRoot(bookmark: outside.bookmark(video), path: video.path, isFolder: false)
        XCTAssertFalse(outside.hold(&root))
        XCTAssertTrue(outside.heldPaths.isEmpty)
    }

    func testClosedFolderIsOfferedOncePerRunAndNeverAfterDecline() throws {
        let video = try file("a.mp4")
        XCTAssertFalse(access().shouldOffer(for: video), "открытую папку разрешать не нужно")
        try close()
        let first = access()
        XCTAssertTrue(first.shouldOffer(for: video))
        XCTAssertFalse(first.shouldOffer(for: video))
        XCTAssertTrue(access().shouldOffer(for: video), "без ответа предложение остаётся на следующий запуск")
        first.decline(folder.path)
        XCTAssertFalse(access().shouldOffer(for: video))
    }

    func testAllowedFolderAndPickedSubtitleSurviveRestart() throws {
        let video = try file("a.mp4"), subtitle = try file("другие.srt")
        let first = access()
        first.allow(folder)
        first.remember(subtitle: subtitle, for: video)
        let again = access()
        XCTAssertTrue(again.heldPaths.contains(folder.path))
        XCTAssertEqual(again.subtitle(for: video)?.path, subtitle.path)
        try FileManager.default.removeItem(at: subtitle)
        XCTAssertNil(access().subtitle(for: video))
    }

    func testLibraryHoldsItsRootsAndLetsGoOnRemoval() async throws {
        let video = try file("a.mp4")
        let store = WatchStore(url: folder.appendingPathComponent("watch.json"))
        let first = LibraryModel(defaults: defaults, store: store, cache: folder, sandboxed: true)
        first.add([video])
        XCTAssertEqual(first.access.heldPaths, [video.path])
        let again = LibraryModel(defaults: defaults, store: store, cache: folder, sandboxed: true)
        for _ in 0..<100 where again.items.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(again.items.map(\.name), ["a.mp4"])
        XCTAssertEqual(again.access.heldPaths, [video.path])
        // Открытое снова получает свежую закладку, а не вторую запись.
        again.add([video])
        XCTAssertEqual(again.roots.count, 1)
        again.remove(video.path)
        XCTAssertTrue(again.access.heldPaths.isEmpty)
        XCTAssertTrue(again.roots.isEmpty)
    }

    func testSaveFolderFollowsTheContainerLink() throws {
        let target = folder.appendingPathComponent("Movies"), link = folder.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertEqual(Sandbox.real(link).path, target.resolvingSymlinksInPath().path)
    }
}
