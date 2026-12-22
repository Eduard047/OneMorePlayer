import XCTest
@testable import PlayerCore

/// Изменения 1.1: дефекты, найденные в версии для Android.
final class LifecycleTests: XCTestCase {
    /// 1.2.1: ведение до самого конца не начинает видео сначала.
    func testReleaseAtTheVeryEndDoesNotRestartThePlayingVideo() {
        XCTAssertEqual(releaseTarget(600, duration: 600, playing: true), 599.5)
        XCTAssertEqual(releaseTarget(599.99, duration: 600, playing: true), 599.5)
        XCTAssertEqual(releaseTarget(300, duration: 600, playing: true), 300)
        // На паузе место остаётся тем, что выбрали.
        XCTAssertEqual(releaseTarget(600, duration: 600, playing: false), 600)
        XCTAssertEqual(releaseTarget(0.2, duration: 0.3, playing: true), 0)
        XCTAssertEqual(releaseTarget(12, duration: 0, playing: true), 12)
    }

    func testHiddenWithBackgroundOffNothingStartsPlaying() {
        XCTAssertFalse(HiddenRules.mayPlay(hidden: true, backgroundAllowed: false, pictureInPicture: false))
        XCTAssertTrue(HiddenRules.mayPlay(hidden: true, backgroundAllowed: true, pictureInPicture: false))
        XCTAssertTrue(HiddenRules.mayPlay(hidden: true, backgroundAllowed: false, pictureInPicture: true))
        XCTAssertTrue(HiddenRules.mayPlay(hidden: false, backgroundAllowed: false, pictureInPicture: false))
    }

    func testCountdownDoesNotOutliveLeaving() {
        XCTAssertEqual(HiddenRules.countdownOnLeaving(backgroundAllowed: false), .stop)
        // С фоном следующая серия идёт сразу: отсчёт у уснувшего приложения сработал бы при возврате.
        XCTAssertEqual(HiddenRules.countdownOnLeaving(backgroundAllowed: true), .playNext)
    }

    func testLastActionIsThePlaceAfterTheAction() {
        var last = LastAction()
        last.note(id: "a", position: 300)
        last.settle(id: "a", position: 2320)
        XCTAssertEqual(last.position, 2320)
        // Само по себе видео идёт дальше: место действия не меняется.
        last.settle(id: "a", position: 2900)
        XCTAssertEqual(last.position, 2320)
        // «Следующая» вручную: это уже другое видео.
        last.note(id: "a", position: 720)
        last.settle(id: "b", position: 0)
        XCTAssertEqual(last.id, "b")
        XCTAssertEqual(last.position, 0)
    }

    func testDragDoesNotMoveToAnotherVideo() {
        var drag = DragOwner()
        XCTAssertTrue(drag.accepts(video: 1))
        XCTAssertTrue(drag.accepts(video: 1))
        XCTAssertFalse(drag.accepts(video: 2))
        XCTAssertFalse(drag.accepts(video: 2))
        drag.release()
        XCTAssertTrue(drag.accepts(video: 2))
    }

    func testSleepAtEndOfVideoBeatsABRepeat() {
        var loop = ABLoop()
        loop.setA(10)
        loop.setB(100)
        XCTAssertEqual(loop.jumpTarget(position: 100, duration: 100), 10)
        XCTAssertNil(loop.jumpTarget(position: 100, duration: 100, stopAtEnd: true))
        XCTAssertNil(loop.jumpTarget(position: 99.8, duration: 99.9, stopAtEnd: true))
        // B в середине: отрезок повторяется, как просили.
        XCTAssertEqual(loop.jumpTarget(position: 100, duration: 500, stopAtEnd: true), 10)
    }

    func testClipKeepsTheChosenAudioTrack() {
        XCTAssertEqual(ClipRules.audioTrack(all: [2, 3], enabled: [3]), 3)
        XCTAssertEqual(ClipRules.audioTrack(all: [2, 3], enabled: [2]), 2)
        // Одна дорожка, или играют все сразу, или неизвестно: копируем как есть.
        XCTAssertNil(ClipRules.audioTrack(all: [2], enabled: [2]))
        XCTAssertNil(ClipRules.audioTrack(all: [2, 3], enabled: [2, 3]))
        XCTAssertNil(ClipRules.audioTrack(all: [2, 3], enabled: []))
    }

    func testKeptClipDoesNotOverwrite() {
        let taken: Set<String> = ["клип.mp4", "клип 2.mp4"]
        XCTAssertEqual(ClipRules.freeName("клип", ext: "mp4") { taken.contains($0) }, "клип 3.mp4")
        XCTAssertEqual(ClipRules.freeName("другой", ext: "mov") { taken.contains($0) }, "другой.mov")
    }
}

final class EpisodeNameTests: XCTestCase {
    private func queue(_ names: [String], current: Int) -> PlayQueue {
        PlayQueue.around("\(current)", in: names.enumerated().map { QueueItem(id: "\($0.offset)", name: $0.element) })
    }

    /// Список по дате: новые сверху, то есть в обратном порядке.
    private func assertSeries(_ ascending: [String], file: StaticString = #filePath, line: UInt = #line) {
        let q = queue(ascending.reversed(), current: ascending.count - 1)
        XCTAssertTrue(q.isSeries, "\(ascending)", file: file, line: line)
        XCTAssertNil(q.previous, "\(ascending)", file: file, line: line)
        XCTAssertEqual(q.next, "\(ascending.count - 2)", "\(ascending)", file: file, line: line)
    }

    func testNamesFromTheAndroidReport() {
        assertSeries(["Vida 01.mp4", "Vida 02.mp4"])
        assertSeries(["Movie night 1.mp4", "Movie night 2.mp4"])
        assertSeries(["Record of Ragnarok 01.mp4", "Record of Ragnarok 02.mp4"])
        assertSeries(["One Piece - 999.mp4", "One Piece - 1000.mp4", "One Piece - 1001.mp4"])
        assertSeries(["One Piece 1000.mp4", "One Piece 1001.mp4"])
        assertSeries(["Лекция 2.0.mp4", "Лекция 2.1.mp4", "Лекция 2.2.mp4"])
        assertSeries(["Шоу s01e1000.mp4", "Шоу s01e1001.mp4"])
    }

    func testFourDigitCameraCountersAreNotEpisodes() {
        for name in ["IMG_1234.MOV", "IMG_E1234.MOV", "MVI_1234.MOV", "DJI_1234.MP4", "GOPR1234.MP4", "SAM_1234.MP4",
                     "VID-20240101-WA0001.mp4", "VID_20240101_123456.mp4", "Video 1234.mp4", "Матрица 1999.mp4"] {
            XCTAssertNil(Episodes.parse(name), name)
        }
    }

    func testAudioLayoutIsStillNotANumber() {
        XCTAssertEqual(Episodes.parse("Сериал 03 5.1.mp4")?.episode, 3)
        XCTAssertEqual(Episodes.parse("Anime - 07 (1080p x265 10bit AAC 2.0).mp4")?.episode, 7)
        XCTAssertNil(Episodes.parse("Фильм (2021) 2160p 4K H.264 DDP5.1.mp4"))
    }
}
