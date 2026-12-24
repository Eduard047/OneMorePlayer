import XCTest
import UIKit
@testable import OneMore

/// Второй движок на MKV, который делается из встроенного образца перекладыванием пакетов.
@MainActor
final class MPVEngineTests: XCTestCase {
    private func mkv() throws -> URL {
        let sample = try XCTUnwrap(Bundle.main.url(forResource: "sample", withExtension: "mp4"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("engine-test.mkv")
        try? FileManager.default.removeItem(at: url)
        try ClipRemux.export(source: sample, from: 0, to: 90, output: url)
        return url
    }

    private func loaded(_ engine: PlayerEngine) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = try XCTUnwrap(scene.windows.first)
        engine.videoView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        window.addSubview(engine.videoView)
        let ready = expectation(description: "ready")
        var done = false
        engine.onEvent = { event in
            if case .ready = event, !done { done = true; ready.fulfill() }
        }
        engine.load(.url(try mkv()))
        await fulfillment(of: [ready], timeout: 30)
    }

    private func wait(_ engine: PlayerEngine, until condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(nanoseconds: 50_000_000) }
    }

    func testLoadsSeeksAndListsTracks() async throws {
        let engine = SwitchingEngine()
        defer { engine.videoView.removeFromSuperview(); engine.shutdown() }
        try await loaded(engine)
        XCTAssertTrue(engine.usesMPV)
        XCTAssertNil(engine.pictureInPictureLayer)
        XCTAssertEqual(engine.duration, 90, accuracy: 0.5)
        engine.seek(to: 30, exact: true)
        XCTAssertEqual(engine.currentTime, 30, accuracy: 0.01)
        try await wait(engine) { !engine.isSeeking }
        XCTAssertEqual(engine.currentTime, 30, accuracy: 0.2)
        for i in 1...40 { engine.seek(to: Double(i), exact: false) }
        engine.seek(to: 55, exact: true)
        try await wait(engine) { !engine.isSeeking }
        XCTAssertEqual(engine.currentTime, 55, accuracy: 0.2)
        let tracks = await engine.tracks()
        XCTAssertEqual(tracks.audio.count, 1)
        XCTAssertNotNil(tracks.selectedAudio)
        engine.step(frames: 1)
        try await wait(engine) { engine.currentTime > 55.01 }
        XCTAssertGreaterThan(engine.currentTime, 55.01)
        XCTAssertFalse(engine.isPlaying)
        engine.play()
        try await wait(engine) { engine.currentTime > 55.5 }
        XCTAssertGreaterThan(engine.currentTime, 55.5)
        let night = await engine.setNightSound(true)
        XCTAssertTrue(night)
    }

    func testFramesSilenceAndClip() async throws {
        let url = try mkv()
        XCTAssertEqual(try XCTUnwrap(ClipRemux.duration(url)), 90, accuracy: 0.5)
        let frames = FrameProvider(media: .file(url), maximumSide: 240)
        let image = await frames.image(at: 40)
        XCTAssertNotNil(image)
        let full = try await FrameProvider.fullFrame(media: .file(url), at: 12)
        XCTAssertGreaterThan(full.size.width, 100)
        let spans = try await SilenceAnalyzer.analyze(.file(url))
        XCTAssertFalse(spans.isEmpty)
        let clip = try await ClipExporter.export(.file(url), from: 10, to: 20, name: "engine-test.mkv", audioTrack: nil)
        XCTAssertEqual(clip.pathExtension, "mp4")
        XCTAssertEqual(try XCTUnwrap(ClipRemux.duration(clip)), 10, accuracy: 3)
    }
}

/// Клипы с субтитрами, паузами и битые файлы лежат рядом с интерфейсными тестами (только симулятор).
@MainActor
final class MPVContentTests: XCTestCase {
    private func media(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OneMoreUITests/MediaExtra/\(name)")
    }

    private final class Log {
        var ready = false
        var failed: String?
        var lines: [String] = []
    }

    private func start(_ name: String) throws -> (MPVEngine, Log) {
        let engine = try XCTUnwrap(MPVEngine())
        let window = try XCTUnwrap((UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first)
        engine.videoView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        window.addSubview(engine.videoView)
        let log = Log()
        engine.onEvent = { event in
            switch event {
            case .ready: log.ready = true
            case .failed(let text): log.failed = text
            case .subtitle(let text?): log.lines.append(text)
            default: break
            }
        }
        engine.load(.url(media(name)))
        return (engine, log)
    }

    private func wait(_ seconds: Double = 30, until condition: () -> Bool) async throws {
        for _ in 0..<Int(seconds * 20) where !condition() { try await Task.sleep(nanoseconds: 50_000_000) }
    }

    private func stop(_ engine: MPVEngine) {
        engine.videoView.removeFromSuperview()
        engine.shutdown()
    }

    func testPlainSubtitle() {
        XCTAssertEqual(MPVEngine.plainSubtitle("{\\an8}<i>Hello</i> there\\NSecond\\hline\n"), "Hello there\nSecond line")
        XCTAssertNil(MPVEngine.plainSubtitle("{\\pos(1,2)} "))
    }

    func testEmbeddedSubtitlesOffByDefaultThenGivenToApp() async throws {
        let (engine, log) = try start("subs.mkv")
        defer { stop(engine) }
        try await wait { log.ready }
        let tracks = await engine.tracks()
        XCTAssertEqual(tracks.subtitles.count, 1)
        XCTAssertNil(tracks.selectedSubtitle)
        engine.play()
        try await wait(2) { false }
        XCTAssertEqual(log.lines, [])
        engine.selectSubtitle(tracks.subtitles.first?.id)
        try await wait(10) { !log.lines.isEmpty }
        XCTAssertEqual(log.lines.last, "Hello there\nSecond line")
    }

    /// «Что он сказал?»: перемотка и тут же субтитры. Ключевые кадры в образце раз в секунду.
    func testSubtitleSwitchRightAfterSeekKeepsExactTime() async throws {
        let (engine, log) = try start("subs.mkv")
        defer { stop(engine) }
        try await wait { log.ready }
        let tracks = await engine.tracks()
        let id = try XCTUnwrap(tracks.subtitles.first?.id)
        engine.seek(to: 20.4, exact: true)
        engine.selectSubtitle(id)
        try await wait { !engine.isSeeking }
        try await wait(2) { false }
        XCTAssertEqual(engine.currentTime, 20.4, accuracy: 0.3)
        let after = await engine.tracks()
        XCTAssertEqual(after.selectedSubtitle, id)
    }

    func testSilenceAndNightGainOnClipWithPauses() async throws {
        let spans = try await SilenceAnalyzer.analyze(.file(media("gaps.mkv")))
        print("SPANS", spans.map { "\($0.start)-\($0.end)" })
        XCTAssertEqual(spans.count, 3)
        XCTAssertEqual(spans.first?.start ?? 0, 5.2, accuracy: 0.4)
        XCTAssertEqual(spans.first?.end ?? 0, 9.8, accuracy: 0.4)
        let (engine, log) = try start("gaps.mkv")
        defer { stop(engine) }
        try await wait { log.ready }
        let night = await engine.setNightSound(true)
        XCTAssertTrue(night)
        engine.play()
        try await wait(3) { false }
        let samples = engine.gain.samples
        let gains = samples.map(\.db)
        print("GAIN", samples.count, gains.min() ?? 0, gains.max() ?? 0)
        XCTAssertGreaterThan(samples.count, 50)
        XCTAssertGreaterThan(gains.map(abs).max() ?? 0, 1)
    }

    /// Выключенный ночной звук и новый файл возвращают обычную громкость.
    func testNightGainIsRemoved() async throws {
        let (engine, log) = try start("gaps.mkv")
        defer { stop(engine) }
        try await wait { log.ready }
        func gain() async -> Double? {
            let core = engine.core
            return await Task.detached { core?.double("volume-gain") }.value
        }
        for leave in ["off", "next file"] {
            let on = await engine.setNightSound(true)
            XCTAssertTrue(on)
            engine.play()
            try await wait(3) { false }
            let during = await gain()
            XCTAssertGreaterThan(abs(during ?? 0), 0.5, leave)
            if leave == "off" {
                _ = await engine.setNightSound(false)
            } else {
                log.ready = false
                engine.load(.url(media("subs.mkv")))
                try await wait { log.ready }
            }
            try await wait(0.5) { false }
            let after = await gain()
            XCTAssertEqual(after ?? -1, 0, accuracy: 0.01, leave)
        }
    }

    /// На паузе выбранная дорожка сразу показывает реплику, а место не меняется.
    func testSubtitleChosenWhilePausedAppears() async throws {
        for round in 1...6 {
            let (engine, log) = try start("subs.mkv")
            try await wait { log.ready }
            engine.seek(to: 12.4, exact: true)
            try await wait { !engine.isSeeking }
            let id = await engine.tracks().subtitles.first?.id
            engine.selectSubtitle(id)
            try await wait(5) { !log.lines.isEmpty }
            XCTAssertFalse(log.lines.isEmpty, "круг \(round)")
            try await wait(0.5) { false }
            XCTAssertEqual(engine.currentTime, 12.4, accuracy: 0.2)
            stop(engine)
        }
    }

    func testClipNeedsRoom() {
        XCTAssertNil(ClipExporter.shortage(fileSize: 1_000_000_000, part: 0.1, free: 200_000_000))
        XCTAssertEqual(ClipExporter.shortage(fileSize: 1_000_000_000, part: 0.5, free: 200_000_000), 570_000_000)
    }

    func testBrokenFilesFailInsteadOfHanging() async throws {
        for name in ["garbage.mkv", "truncated.mkv"] {
            let (engine, log) = try start(name)
            try await wait(25) { log.failed != nil }
            print("BROKEN", name, log.ready, log.failed ?? "-")
            XCTAssertNotNil(log.failed, name)
            stop(engine)
        }
    }
}
