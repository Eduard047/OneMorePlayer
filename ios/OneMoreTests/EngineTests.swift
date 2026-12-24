import AVFoundation
import XCTest
import PlayerCore
@testable import OneMore

/// Проверки частей на AVFoundation по встроенному образцу (90 с: 4 с звука, 2 с тишины по кругу).
/// Образец кладётся в приложение только в сборке Debug.
@MainActor
final class EngineTests: XCTestCase {
    private func sampleURL() throws -> URL {
        try XCTUnwrap(Bundle.main.url(forResource: "sample", withExtension: "mp4"), "нет образца: нужна сборка Debug")
    }

    private func loadedEngine() async throws -> AVPlayerEngine {
        let engine = AVPlayerEngine()
        let ready = expectation(description: "ready")
        var done = false
        engine.onEvent = { event in
            if case .ready = event, !done {
                done = true
                ready.fulfill()
            }
        }
        engine.load(.url(try sampleURL()))
        await fulfillment(of: [ready], timeout: 20)
        return engine
    }

    func testLoadsAndSeeks() async throws {
        let engine = try await loadedEngine()
        defer { engine.shutdown() }
        XCTAssertEqual(engine.duration, 90, accuracy: 0.5)
        engine.seek(to: 30, exact: true)
        XCTAssertEqual(engine.currentTime, 30, accuracy: 0.01)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(engine.currentTime, 30, accuracy: 0.2)
    }

    func testRapidSeeksEndAtTheNewest() async throws {
        let engine = try await loadedEngine()
        defer { engine.shutdown() }
        for i in 1...40 { engine.seek(to: Double(i), exact: false) }
        engine.seek(to: 55, exact: true)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertEqual(engine.currentTime, 55, accuracy: 0.2)
    }

    func testSilenceAnalyzerFindsPauses() async throws {
        let spans = try await SilenceAnalyzer.analyze(AVURLAsset(url: try sampleURL()))
        XCTAssertTrue((14...16).contains(spans.count), "найдено \(spans.count)")
        let first = try XCTUnwrap(spans.first)
        XCTAssertEqual(first.start, 4.15, accuracy: 0.3)
        XCTAssertEqual(first.end, 5.85, accuracy: 0.3)
    }

    func testNightSoundAttaches() async throws {
        let engine = try await loadedEngine()
        defer { engine.shutdown() }
        let on = await engine.setNightSound(true)
        XCTAssertTrue(on)
        engine.play()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertFalse(engine.nightSoundUnsupported)
        XCTAssertGreaterThan(engine.currentTime, 0.5)
    }

    /// MP4 с дорожкой mov_text «по умолчанию»: сама она не включается, а выбранная работает.
    func testDefaultSubtitleTrackStaysOff() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Media/default-sub.mp4")

        // Что делает сам AVPlayer, без нашего движка: только для отчёта.
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        for _ in 0..<100 where item.status != .readyToPlay { try await Task.sleep(nanoseconds: 100_000_000) }
        let loaded = try await asset.loadMediaSelectionGroup(for: .legible)
        let group = try XCTUnwrap(loaded)
        let raw = item.currentMediaSelection.selectedMediaOption(in: group)?.displayName ?? "none"
        print("AVPLAYER_DEFAULT_SUBTITLE=\(raw)")
        player.replaceCurrentItem(with: nil)

        let engine = AVPlayerEngine()
        defer { engine.shutdown() }
        let ready = expectation(description: "ready")
        var done = false
        engine.onEvent = { event in
            if case .ready = event, !done {
                done = true
                ready.fulfill()
            }
        }
        engine.load(.url(url))
        await fulfillment(of: [ready], timeout: 20)
        let list = await engine.tracks()
        XCTAssertFalse(list.subtitles.isEmpty) // AVFoundation добавляет и «форсированный» вариант дорожки
        XCTAssertNil(list.selectedSubtitle)
        engine.play()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let later = await engine.tracks()
        XCTAssertNil(later.selectedSubtitle, "система включила дорожку сама")
        engine.selectSubtitle(0)
        let chosen = await engine.tracks()
        XCTAssertEqual(chosen.selectedSubtitle, 0)
        engine.selectSubtitle(nil)
        let off = await engine.tracks()
        XCTAssertNil(off.selectedSubtitle)
    }

    func testClipExport() async throws {
        let url = try await ClipExporter.export(AVURLAsset(url: try sampleURL()), from: 10, to: 20, name: "sample.mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        // Без перекодирования границы могут сдвинуться к ключевым кадрам (здесь каждые 2 с).
        XCTAssertEqual(duration, 10, accuracy: 3)
    }

    func testFrames() async throws {
        let provider = FrameProvider(asset: AVURLAsset(url: try sampleURL()))
        let image = await provider.image(at: 45)
        XCTAssertNotNil(image)
    }
}

/// Обмен местом через iCloud внутри приложения: облако подменено памятью.
@MainActor
final class CloudPlayerTests: XCTestCase {
    private func makeApp(_ cloud: MemoryKeyValues) throws -> AppModel {
        let suite = "cloud-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        return AppModel(defaults: defaults, storeURL: url, cloud: cloud)
    }

    private func put(_ cloud: MemoryKeyValues, _ content: String, position: Double) throws {
        let entry = CloudPosition(position: position, duration: 90, watched: false,
                                  movedAt: Date().timeIntervalSince1970 + 5)
        cloud.set(try JSONEncoder().encode(entry), for: CloudSync.key(for: content))
    }

    /// При запуске в облаке ещё старая запись, новая приходит чуть позже: своё старое место её не затирает.
    func testLaunchWaitsForNewsBeforeSending() async throws {
        let suite = "cloud-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = WatchStore(url: FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json"))
        let content = "c:1000:00000000000000aa", key = CloudSync.key(for: content), cloud = MemoryKeyValues()
        store.identify("film", content: content)
        store.update("film") { $0.duration = 90; $0.position = 40 }
        let sync = CloudPositions(store: store, cloud: cloud, settings: AppSettings(defaults: defaults), catchUpDelay: 1) {}
        XCTAssertEqual(cloud.writes, 0, "отправлено до новостей")
        try put(cloud, content, position: 70)
        sync.remoteChanged()
        XCTAssertEqual(store.state("film").position, 70)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let kept = try JSONDecoder().decode(CloudPosition.self, from: XCTUnwrap(cloud.data(for: key)))
        XCTAssertEqual(kept.position, 70)

        // Новостей нет: своё место уходит после ожидания.
        let other = "c:2000:00000000000000bb"
        store.identify("second", content: other)
        store.update("second") { $0.duration = 90; $0.position = 20 }
        sync.refresh()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertNotNil(cloud.data(for: CloudSync.key(for: other)))
    }

    func testRemoteNewsNeverMovesAnOpenVideo() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "sample", withExtension: "mp4"))
        let content = try XCTUnwrap(ContentKey.read(url))
        let cloud = MemoryKeyValues()
        let app = try makeApp(cloud)
        try put(cloud, content, position: 30)
        let item = VideoItem(id: "cloud-sample", name: "sample.mp4", source: .file(url), folderKey: "cloud",
                             folderName: "cloud", date: Date(), size: 0, duration: 0)
        let model = PlayerModel(app: app, request: PlayRequest(item: item, queue: [item], folderKey: "cloud"))
        model.start()
        for _ in 0..<200 where model.duration <= 0 { try await Task.sleep(nanoseconds: 100_000_000) }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        model.engine.pause()
        try await Task.sleep(nanoseconds: 500_000_000)
        // Пришедшее до готовности применилось.
        let before = model.engine.currentTime
        XCTAssertEqual(before, 30, accuracy: 3)
        // Позже записи с другого устройства: открытое видео стоит, где стояло.
        try await Task.sleep(nanoseconds: 5_500_000_000)
        try put(cloud, content, position: 70)
        app.cloud.remoteChanged()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(model.engine.currentTime, before, accuracy: 0.5)
        model.close()
        XCTAssertEqual(app.store.state(item.id).position, 70)
    }

    func testSwitchingOffStopsWriting() throws {
        let cloud = MemoryKeyValues()
        let app = try makeApp(cloud)
        app.store.identify("a", content: "c:10:0123456789abcdef")
        app.settings.cloudSync = false
        app.store.update("a") { $0.position = 100; $0.duration = 200 }
        app.storeChanged()
        app.cloud.refresh()
        app.cloud.remoteChanged()
        XCTAssertEqual(cloud.writes, 0)
        app.settings.cloudSync = true
        XCTAssertEqual(cloud.writes, 1)
        app.settings.deleteCloudPlaces()
        XCTAssertTrue(cloud.keys.isEmpty)
        XCTAssertEqual(app.store.state("a").position, 100)
    }
}
