import XCTest
@testable import PlayerCore

final class CloudSyncTests: XCTestCase {
    private final class Clock { var time = Date(timeIntervalSince1970: 1_800_000_000) }
    private let clock = Clock()
    private let cloud = MemoryKeyValues()
    private let content = "c:1500000000:0123456789abcdef"

    private func store(_ file: URL? = nil) -> WatchStore {
        let url = file ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let clock = clock
        let s = WatchStore(url: url) { clock.time }
        s.cloud = cloud
        return s
    }

    private func watch(_ s: WatchStore, _ id: String, to position: Double, watched: Bool = false, pushNow: Bool = true) {
        s.update(id) {
            $0.position = position
            $0.duration = 3000
            $0.watched = watched
            $0.lastOpened = self.clock.time
        }
        s.save(pushNow: pushNow)
    }

    private func wait(_ seconds: Double) { clock.time += seconds }

    private var sent: CloudPosition? {
        cloud.data(for: CloudSync.key(for: content)).flatMap { try? JSONDecoder().decode(CloudPosition.self, from: $0) }
    }

    private func put(_ position: Double, duration: Double = 3000, watched: Bool = false, at: Double? = nil) {
        let e = CloudPosition(position: position, duration: duration, watched: watched,
                              movedAt: at ?? clock.time.timeIntervalSince1970)
        cloud.set(try! JSONEncoder().encode(e), for: CloudSync.key(for: content))
    }

    func testPhoneThenMacAndBack() {
        for names in [("phone", "mac"), ("mac", "phone")] {
            CloudSync.removeAll(from: cloud)
            let a = store(), b = store()
            a.identify(names.0, content: content)
            watch(a, names.0, to: 600)
            wait(10)
            XCTAssertEqual(b.needingContent([(id: names.1, size: 1_500_000_000), (id: "other", size: 7)]), [names.1])
            b.identify(names.1, content: content)
            XCTAssertEqual(b.state(names.1).position, 600)
            XCTAssertEqual(b.state(names.1).duration, 3000)
            XCTAssertNotNil(b.state(names.1).lastOpened)
            XCTAssertFalse(b.isNew(names.1))
            watch(b, names.1, to: 900)
            XCTAssertTrue(a.syncCloud())
            XCTAssertEqual(a.state(names.0).position, 900)
            wait(10)
            watch(a, names.0, to: 3000, watched: true)
            XCTAssertTrue(b.syncCloud())
            XCTAssertTrue(b.state(names.1).watched)
        }
    }

    func testOfflineConflictNewerWins() {
        let a = store(), b = store()
        a.cloud = nil
        b.cloud = nil
        a.identify("a", content: content)
        b.identify("b", content: content)
        watch(a, "a", to: 100)
        wait(60)
        watch(b, "b", to: 200)
        // Старый отправляет последним.
        b.cloud = cloud
        b.syncCloud()
        a.cloud = cloud
        a.syncCloud()
        XCTAssertEqual(a.state("a").position, 200)
        XCTAssertEqual(sent?.position, 200)
        // Сервер откатил ключ на старое значение: свежее отправляется заново.
        put(100, at: clock.time.timeIntervalSince1970 - 60)
        XCTAssertFalse(b.syncCloud())
        XCTAssertEqual(sent?.position, 200)
    }

    func testThrottleAndTinyChanges() {
        let s = store()
        s.identify("a", content: content)
        watch(s, "a", to: 100, pushNow: false)
        wait(5)
        watch(s, "a", to: 105, pushNow: false)
        XCTAssertEqual(cloud.writes, 1)
        wait(55)
        watch(s, "a", to: 160, pushNow: false)
        XCTAssertEqual(cloud.writes, 2)
        wait(2)
        watch(s, "a", to: 167, pushNow: false)
        XCTAssertEqual(cloud.writes, 2)
        s.save() // пауза: без ожидания
        XCTAssertEqual(sent?.position, 167)
        wait(1)
        watch(s, "a", to: 170)
        wait(1)
        XCTAssertEqual(cloud.writes, 3)
        watch(s, "a", to: 170, watched: true)
        XCTAssertEqual(cloud.writes, 4)
    }

    func testOnlyPlaceChangesMoveTime() {
        let s = store()
        watch(s, "a", to: 100)
        let moved = s.state("a").movedAt
        wait(100)
        s.update("a") {
            $0.lastOpened = self.clock.time
            $0.bookmarks = [1]
            $0.subtitleOffset = 2
            $0.position = 100.4
        }
        XCTAssertEqual(s.state("a").movedAt, moved)
    }

    func testHeldVideoIsNotTouched() {
        let s = store()
        s.identify("a", content: content)
        watch(s, "a", to: 100)
        s.hold("a")
        wait(100)
        put(700)
        XCTAssertFalse(s.syncCloud())
        watch(s, "a", to: 100) // стоит на паузе и закрывается: чужое не перебивается
        XCTAssertEqual(sent?.position, 700)
        XCTAssertTrue(s.hold(nil))
        XCTAssertEqual(s.state("a").position, 700)
    }

    func testRecordWithoutMovedAt() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let opened = clock.time.timeIntervalSinceReferenceDate
        try Data("""
        {"videos":{"a":{"position":50,"duration":3000,"lastOpened":\(opened),"content":"\(content)"}}}
        """.utf8).write(to: url)
        let s = store(url)
        XCTAssertNil(s.state("a").movedAt)
        XCTAssertEqual(s.state("a").position, 50)
        put(700, at: clock.time.timeIntervalSince1970 - 100)
        XCTAssertFalse(s.syncCloud())
        XCTAssertEqual(s.state("a").position, 50)
        put(700, at: clock.time.timeIntervalSince1970 + 100)
        XCTAssertTrue(s.syncCloud())
        XCTAssertEqual(s.state("a").position, 700)
    }

    func testJunkAndFutureAreIgnored() {
        let s = store()
        s.identify("a", content: content)
        watch(s, "a", to: 100)
        wait(100)
        let now = clock.time.timeIntervalSince1970
        let junk = ["", "[]", "{}", "{\"position\":\"x\"}",
                    "{\"position\":NaN,\"duration\":3000,\"watched\":false,\"movedAt\":\(now)}",
                    "{\"position\":-1,\"duration\":3000,\"watched\":false,\"movedAt\":\(now)}",
                    "{\"position\":4000,\"duration\":3000,\"watched\":false,\"movedAt\":\(now)}",
                    "{\"position\":4000,\"duration\":5000,\"watched\":false,\"movedAt\":\(now)}",
                    "{\"position\":5,\"duration\":0,\"watched\":false,\"movedAt\":\(now)}",
                    "{\"position\":5,\"duration\":3000,\"watched\":false,\"movedAt\":\(now + 90_000)}"]
        for text in junk {
            cloud.set(Data(text.utf8), for: CloudSync.key(for: content))
            XCTAssertFalse(s.syncCloud(push: false), text)
            XCTAssertEqual(s.state("a").position, 100, text)
        }
        cloud.set(Data([1]), for: "v1.junk")
        cloud.set(Data([1]), for: "other")
        XCTAssertFalse(s.syncCloud())
    }

    func testLimitAndKeyLength() {
        let s = store()
        for i in 0..<(CloudSync.limit + 20) {
            s.identify("f\(i)", content: "c:\(i + 1):0123456789abcdef")
            watch(s, "f\(i)", to: 100)
            wait(1)
        }
        cloud.set(Data([1]), for: "other")
        XCTAssertEqual(cloud.keys.filter { $0.hasPrefix("v1.") }.count, CloudSync.limit)
        XCTAssertNil(cloud.data(for: CloudSync.key(for: "c:1:0123456789abcdef")))
        XCTAssertNotNil(cloud.data(for: CloudSync.key(for: "c:520:0123456789abcdef")))
        let writes = cloud.writes
        s.syncCloud() // старые сверх предела не гоняются туда-сюда
        XCTAssertEqual(cloud.writes, writes)
        XCTAssertLessThanOrEqual(CloudSync.key(for: "c:999999999999999:ffffffffffffffff").utf16.count, 40)
        CloudSync.removeAll(from: cloud)
        XCTAssertEqual(cloud.keys, ["other"])
    }

    func testOffAndPhotos() {
        let s = store()
        s.cloud = nil
        s.identify("a", content: content)
        watch(s, "a", to: 100)
        XCTAssertEqual(cloud.writes, 0)
        XCTAssertEqual(s.needingContent([(id: "b", size: 9)]), [])
        s.cloud = cloud
        watch(s, "photo", to: 100) // нет ключа содержимого
        XCTAssertEqual(cloud.writes, 0)
        s.syncCloud()
        XCTAssertEqual(cloud.keys, [CloudSync.key(for: content)])
    }
}
