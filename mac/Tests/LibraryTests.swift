import XCTest
import PlayerCore
@testable import OneMoreMac

final class LibraryTests: XCTestCase {
    private var media: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../qa/media").standardizedFileURL
    }

    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testArrows() {
        let rows = [["c1", "c2", "c3"], ["a", "b"], ["d"]]
        XCTAssertEqual(LibraryNav.move(nil, dx: 1, dy: 0, rows: rows), "c1")
        XCTAssertEqual(LibraryNav.move("c3", dx: 1, dy: 0, rows: rows), "a")
        XCTAssertEqual(LibraryNav.move("c3", dx: 0, dy: 1, rows: rows), "b")
        XCTAssertEqual(LibraryNav.move("b", dx: 0, dy: 1, rows: rows), "d")
        XCTAssertEqual(LibraryNav.move("d", dx: 0, dy: 1, rows: rows), "d")
        XCTAssertEqual(LibraryNav.move("c1", dx: -1, dy: 0, rows: rows), "c1")
        XCTAssertNil(LibraryNav.move("a", dx: 1, dy: 0, rows: []))
        XCTAssertEqual(LibraryNav.rows(["1", "2", "3"], columns: 2), [["1", "2"], ["3"]])
    }

    func testScanFindsVideosOnceAndRespectsHidden() throws {
        let folder = try temporary()
        for name in ["a.mp4", "b.mkv", "notes.txt"] { try Data([0]).write(to: folder.appendingPathComponent(name)) }
        let roots = [LibraryRoot(bookmark: nil, path: folder.path, isFolder: true),
                     LibraryRoot(bookmark: nil, path: folder.appendingPathComponent("a.mp4").path, isFolder: false)]
        let all = LibraryModel.read(roots, hidden: [])
        XCTAssertEqual(all.map(\.name).sorted(), ["a.mp4", "b.mkv"])
        let b = try XCTUnwrap(all.first { $0.name == "b.mkv" })
        XCTAssertEqual(LibraryModel.read(roots, hidden: [b.id]).map(\.name), ["a.mp4"])
    }

    func testSilentVideoGivesThumbnailQuickly() {
        let began = Date()
        var length = 0.0
        Offline.frames(url: media.appendingPathComponent("vertical_noaudio.mp4"), count: 5, first: 0, step: 5) { _, _, duration in
            length = duration
            return false
        }
        XCTAssertEqual(length, 20, accuracy: 0.5)
        XCTAssertLessThan(Date().timeIntervalSince(began), 4)
    }

    @MainActor
    func testAddedFoldersSurviveRestart() async throws {
        let folder = try temporary()
        try Data([0]).write(to: folder.appendingPathComponent("a.mp4"))
        let suite = "onemore-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let store = WatchStore(url: folder.appendingPathComponent("watch.json"))
        LibraryModel(defaults: defaults, store: store, cache: folder).add([folder])
        let again = LibraryModel(defaults: defaults, store: store, cache: folder)
        for _ in 0..<100 where again.items.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(again.items.map(\.name), ["a.mp4"])
    }

    func testCutKeepsContainerAndDoesNotOverwrite() throws {
        let folder = try temporary()
        for name in ["h264_aac.mp4", "h264_ac3.mkv"] {
            let source = media.appendingPathComponent(name)
            let ext = ClipExport.fileExtension(for: source)
            XCTAssertEqual(ext, source.pathExtension)
            let output = ClipExport.freeName(in: folder, base: "clip", ext: ext)
            try ClipExport.export(source: source, from: 0, to: 2, output: output)
            let size = try XCTUnwrap(output.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            XCTAssertGreaterThan(size, 1000, name)
            XCTAssertNotEqual(ClipExport.freeName(in: folder, base: "clip", ext: ext), output)
        }
    }

    func testCutOfGarbageFailsAndLeavesNothing() throws {
        let folder = try temporary()
        let output = folder.appendingPathComponent("x.mp4")
        XCTAssertThrowsError(try ClipExport.export(source: media.appendingPathComponent("garbage.mp4"), from: 0, to: 1, output: output))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }
}
