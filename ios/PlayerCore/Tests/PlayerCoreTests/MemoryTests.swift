import XCTest
@testable import PlayerCore

final class ContentKeyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func file(_ name: String, _ data: Data) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func bytes(_ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
    }

    func testHash() {
        XCTAssertEqual(ContentKey.fnv1a(Data()), 0xcbf29ce484222325)
        XCTAssertEqual(ContentKey.fnv1a(Data("a".utf8)), 0xaf63dc4c8601ec8c)
        XCTAssertEqual(ContentKey.fnv1a(Data("foobar".utf8)), 0x85944171f73967e8)
    }

    func testSameContentUnderAnotherName() throws {
        let data = bytes(300_000)
        let one = ContentKey.read(try file("a.mp4", data))
        XCTAssertNotNil(one)
        XCTAssertEqual(one, ContentKey.read(try file("b.mp4", data)))
        XCTAssertEqual(ContentKey.size(of: one!), 300_000)
        XCTAssertNil(ContentKey.size(of: "file:a.mp4|300000"))
    }

    func testEndsDecideAndMiddleDoesNot() throws {
        let data = bytes(300_000)
        let original = ContentKey.read(try file("a", data))
        for (index, same) in [(0, false), (65_535, false), (150_000, true), (234_464, false), (299_999, false)] {
            var changed = data
            changed[index] ^= 1
            XCTAssertEqual(ContentKey.read(try file("c\(index)", changed)) == original, same, "байт \(index)")
        }
    }

    func testSmallEmptyAndMissing() throws {
        XCTAssertEqual(ContentKey.read(try file("s", Data("abc".utf8))),
                       ContentKey.make(size: 3, head: Data("abc".utf8), tail: Data("abc".utf8)))
        XCTAssertNil(ContentKey.read(try file("e", Data())))
        XCTAssertNil(ContentKey.read(directory.appendingPathComponent("нет")))
    }
}

final class ContentIdentityTests: XCTestCase {
    private var url: URL!
    private let key = "c:100:00000000000000aa"

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: url)
    }

    /// Файл, записанный версией 1.1: без content, aliases и folders.
    private func store11() throws -> WatchStore {
        let json = """
        {"videos":{"file:a.mp4|100":{"position":600,"duration":3600,"watched":false,"bookmarks":[5],
        "subtitleOffset":0,"lastOpened":700000000}},"intros":{},"hintsShown":["replay"]}
        """
        try Data(json.utf8).write(to: url)
        return WatchStore(url: url)
    }

    func testProgressOf11IsReadAndFollowsARename() throws {
        let store = try store11()
        XCTAssertEqual(store.state("file:a.mp4|100").position, 600)
        let files: [(id: String, size: Int64)] = [("file:a.mp4|100", 100), ("file:b.mp4|100", 100), ("file:b.mp4|101", 101)]
        XCTAssertEqual(store.needingContent(files), ["file:a.mp4|100"], "про содержимое ещё ничего не известно")
        store.identify("file:a.mp4|100", content: key)
        XCTAssertEqual(store.needingContent(files), ["file:b.mp4|100"])
        store.identify("file:b.mp4|100", content: key)
        XCTAssertEqual(store.state("file:b.mp4|100").position, 600)
        XCTAssertFalse(store.isNew("file:b.mp4|100"))
        store.update("file:b.mp4|100") { $0.position = 900 }
        XCTAssertEqual(store.state("file:a.mp4|100").position, 900)
        store.save()
        XCTAssertEqual(WatchStore(url: url).state("file:b.mp4|100").position, 900)
    }

    func testAnotherContentIsNotGivenThePlace() throws {
        let store = try store11()
        store.identify("file:a.mp4|100", content: key)
        store.identify("file:b.mp4|100", content: "c:100:00000000000000bb")
        XCTAssertEqual(store.state("file:b.mp4|100").position, 0)
        XCTAssertTrue(store.isNew("file:b.mp4|100"))
    }

    func testSameNameAndSizeIsTrustedAndContentUpdated() throws {
        let store = try store11()
        store.identify("file:a.mp4|100", content: key)
        store.identify("file:a.mp4|100", content: "c:100:00000000000000cc")
        XCTAssertEqual(store.state("file:a.mp4|100").position, 600)
        XCTAssertEqual(store.state("file:a.mp4|100").content, "c:100:00000000000000cc")
    }

    func testContentOutranksAReusedName() throws {
        let store = try store11()
        store.identify("file:a.mp4|100", content: key)
        store.identify("file:x.mp4|100", content: "c:100:00000000000000bb")
        store.update("file:x.mp4|100") { $0.position = 50 }
        // Файл x переименовали в a.mp4, прежний a лежит теперь под именем old.
        store.identify("file:a.mp4|100", content: "c:100:00000000000000bb")
        XCTAssertEqual(store.state("file:a.mp4|100").position, 50)
        store.identify("file:old.mp4|100", content: key)
        XCTAssertEqual(store.state("file:old.mp4|100").position, 600)
    }

    func testTwoRecordsOfOneFileAreMerged() throws {
        let store = try store11()
        store.update("file:copy.mp4|100") {
            $0.position = 1200
            $0.duration = 3600
            $0.lastOpened = Date()
            $0.bookmarks = [5.5, 40]
        }
        store.identify("file:a.mp4|100", content: key)
        store.identify("file:copy.mp4|100", content: key)
        for id in ["file:a.mp4|100", "file:copy.mp4|100"] {
            XCTAssertEqual(store.state(id).position, 1200, id)
            XCTAssertEqual(store.state(id).bookmarks, [5.5, 40], "метки ближе секунды это одна: " + id)
        }
        XCTAssertEqual(store.data.videos.count, 1)
    }

    func testUnreadFileKeepsNameAndSize() throws {
        let store = try store11()
        XCTAssertFalse(store.identify("file:a.mp4|100", content: nil))
        XCTAssertEqual(store.state("file:a.mp4|100").position, 600)
    }

    func testFirstOpenRemembersContentAndStaysNew() {
        let store = WatchStore(url: url)
        store.identify("file:n.mp4|100", content: key)
        XCTAssertTrue(store.isNew("file:n.mp4|100"))
        XCTAssertEqual(store.state("file:n.mp4|100").content, key)
    }

    func testResumeGate() {
        var gate = ResumeGate(target: 600)
        gate.observe(0)
        gate.observe(100)
        XCTAssertFalse(gate.isOpen, "ноль не должен затереть место")
        gate.observe(597)
        XCTAssertTrue(gate.isOpen)
        var moved = ResumeGate(target: 600)
        moved.userMoved()
        XCTAssertTrue(moved.isOpen)
        XCTAssertTrue(ResumeGate().isOpen)
    }
}

final class PauseRewindTests: XCTestCase {
    private func back(pause: Double, outside: Bool = false, at position: Double = 100) -> Double? {
        var rewind = PauseRewind()
        rewind.paused(position: position, now: 1000, byOutside: outside)
        return rewind.resumed(position: position, now: 1000 + pause)
    }

    func testSteps() {
        XCTAssertNil(back(pause: 59))
        XCTAssertEqual(back(pause: 60), 97)
        XCTAssertEqual(back(pause: 599), 97)
        XCTAssertEqual(back(pause: 600), 95)
        XCTAssertEqual(back(pause: 1, outside: true), 95)
        XCTAssertEqual(back(pause: 700, at: 2), 0)
        XCTAssertNil(back(pause: 700, at: 0))
    }

    func testCallDuringAPauseCounts() {
        var rewind = PauseRewind()
        rewind.paused(position: 100, now: 0, byOutside: false)
        rewind.paused(position: 100, now: 5, byOutside: true)
        XCTAssertEqual(rewind.resumed(position: 100, now: 10), 95)
        XCTAssertNil(rewind.resumed(position: 100, now: 2000), "пауза уже кончилась")
    }

    func testRepeatedPausesDoNotAddUp() {
        var rewind = PauseRewind()
        rewind.paused(position: 100, now: 0, byOutside: true)
        XCTAssertEqual(rewind.resumed(position: 100, now: 1), 95)
        rewind.paused(position: 96, now: 2, byOutside: true)
        XCTAssertEqual(rewind.resumed(position: 96, now: 3), 95)
        rewind.paused(position: 95, now: 4, byOutside: true)
        XCTAssertNil(rewind.resumed(position: 95, now: 5))
    }

    func testMoveAndResetCancel() {
        var rewind = PauseRewind()
        rewind.paused(position: 100, now: 0, byOutside: true)
        XCTAssertNil(rewind.resumed(position: 130, now: 900))
        rewind.paused(position: 100, now: 0, byOutside: true)
        rewind.reset()
        XCTAssertNil(rewind.resumed(position: 100, now: 900))
    }
}

final class FolderMemoryTests: XCTestCase {
    func testSurvivesARestartAndOldFilesLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = WatchStore(url: url)
        var memory = FolderMemory()
        memory.audioLanguage = "en"
        memory.speed = 1.5
        memory.subtitlesOn = false
        memory.zoomFill = true
        store.setFolderMemory(memory, folder: "dir:A")
        store.save()
        let again = WatchStore(url: url)
        XCTAssertEqual(again.folderMemory("dir:A"), memory)
        XCTAssertEqual(again.folderMemory("dir:B"), FolderMemory())
        XCTAssertEqual(try JSONDecoder().decode(WatchData.self, from: Data("{}".utf8)), WatchData())
    }

    func testEmbeddedOrFile() {
        var memory = FolderMemory()
        XCTAssertFalse(memory.wantsEmbeddedSubtitles)
        memory.subtitlesOn = true
        XCTAssertFalse(memory.wantsEmbeddedSubtitles, "выбраны субтитры из файла")
        memory.subtitleName = "Русские"
        XCTAssertTrue(memory.wantsEmbeddedSubtitles)
    }

    func testTrackMatch() {
        let tracks = [
            TrackMatch.Candidate(id: 0, language: "ru", name: "Дубляж"),
            TrackMatch.Candidate(id: 1, language: "en", name: "Original"),
            TrackMatch.Candidate(id: 2, language: "ru", name: "Original"),
        ]
        XCTAssertEqual(TrackMatch.best(tracks, language: "ru", name: "original"), 2)
        XCTAssertEqual(TrackMatch.best(tracks, language: "de", name: "Original"), 1)
        XCTAssertEqual(TrackMatch.best(tracks, language: "EN", name: "Другая"), 1)
        XCTAssertNil(TrackMatch.best(tracks, language: "de", name: "Другая"))
        XCTAssertNil(TrackMatch.best(tracks, language: nil, name: nil))
        XCTAssertNil(TrackMatch.best(tracks, language: "", name: " "))
    }

    func testZoomRestore() {
        var zoom = Zoom()
        zoom.restore(scale: 2)
        XCTAssertEqual(zoom.scale, 2)
        zoom.restore(scale: 9)
        XCTAssertEqual(zoom.scale, Zoom.maximum)
        zoom.restore(scale: .nan)
        XCTAssertEqual(zoom.scale, 1)
    }
}

final class SubtitleMatchTests: XCTestCase {
    func testLanguageOfThePhoneComesFirst() {
        let files = ["a.rus.srt", "a.eng.srt", "a.ukr.srt", "a.de.srt"].map { (name: $0, nested: false) }
        XCTAssertEqual(SubtitleMatch.pick(video: "a.mp4", files: files), 0)
        XCTAssertEqual(SubtitleMatch.pick(video: "a.mp4", files: files, language: "en"), 1)
        XCTAssertEqual(SubtitleMatch.pick(video: "a.mp4", files: files, language: "uk"), 2)
        XCTAssertEqual(SubtitleMatch.pick(video: "a.mp4", files: files, language: "de"), 3)
    }

    private func pick(_ video: String, _ names: [String], nested: Set<String> = []) -> String? {
        let files = names.map { (name: $0, nested: nested.contains($0)) }
        return SubtitleMatch.pick(video: video, files: files).map { names[$0] }
    }

    func testNames() {
        XCTAssertEqual(pick("Film.mp4", ["Film.srt"]), "Film.srt")
        XCTAssertEqual(pick("Film.mp4", ["film.VTT"]), "film.VTT")
        XCTAssertNil(pick("Film.mp4", ["Film 2.srt", "Filmography.srt", "Film.txt", "Other.srt"]))
        XCTAssertEqual(pick("Film.mp4", ["Film.en.srt", "Film.rus.srt"]), "Film.rus.srt")
        XCTAssertEqual(pick("Film.mp4", ["Film.rus.srt", "Film.srt"]), "Film.srt")
        XCTAssertEqual(pick("Film.mp4", ["Film.rus.forced.srt", "Film.eng.srt"]), "Film.eng.srt")
        XCTAssertEqual(pick("Film.mp4", ["Film.vtt", "Film.srt"]), "Film.srt")
        XCTAssertEqual(pick("Ёлки.mp4", ["елки [рус].srt"]), "елки [рус].srt")
        XCTAssertEqual(pick("s01e01.mp4", ["s01e01.srt", "s01e010.srt"]), "s01e01.srt")
        XCTAssertNil(pick("s01e01.mp4", ["s01e010.srt"]))
        XCTAssertNil(pick(".mp4", ["a.srt"]))
    }

    func testFindsNextToTheVideoAndInSubsFolder() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: root.appendingPathComponent("Subs"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("Other"), withIntermediateDirectories: true)
        let video = root.appendingPathComponent("a.mp4")
        XCTAssertNil(SubtitleMatch.find(for: video))
        try Data().write(to: root.appendingPathComponent("Other/a.srt"))
        XCTAssertNil(SubtitleMatch.find(for: video))
        try Data().write(to: root.appendingPathComponent("Subs/a.srt"))
        XCTAssertEqual(SubtitleMatch.find(for: video)?.pathComponents.suffix(2), ["Subs", "a.srt"])
        try Data().write(to: root.appendingPathComponent("a.srt"))
        XCTAssertEqual(SubtitleMatch.find(for: video)?.pathComponents.suffix(2),
                       [root.lastPathComponent, "a.srt"])
        XCTAssertNil(SubtitleMatch.find(for: root.appendingPathComponent("нет/a.mp4")))
    }
}
