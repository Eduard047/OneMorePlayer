import XCTest
@testable import PlayerCore

final class TimeFormatTests: XCTestCase {
    func testClock() {
        XCTAssertEqual(TimeFormat.clock(0), "0:00")
        XCTAssertEqual(TimeFormat.clock(9.9), "0:09")
        XCTAssertEqual(TimeFormat.clock(754), "12:34")
        XCTAssertEqual(TimeFormat.clock(3723), "1:02:03")
        XCTAssertEqual(TimeFormat.clock(-5), "0:00")
        XCTAssertEqual(TimeFormat.clock(.nan), "0:00")
        XCTAssertEqual(TimeFormat.clock(.infinity), "0:00")
    }

    func testLabels() {
        XCTAssertEqual(TimeFormat.scrub(delta: 42, target: 755), "+0:42 → 12:35")
        XCTAssertEqual(TimeFormat.scrub(delta: -5, target: 10), "−0:05 → 0:10")
        XCTAssertEqual(TimeFormat.series(side: .right, total: 20), "+20 с")
        XCTAssertEqual(TimeFormat.series(side: .left, total: 10), "−10 с")
        XCTAssertEqual(TimeFormat.speed(1), "1×")
        XCTAssertEqual(TimeFormat.speed(1.25), "1,25×")
        XCTAssertEqual(TimeFormat.speed(1.5), "1,5×")
        XCTAssertEqual(TimeFormat.fileSize(320_425), "320 КБ")
        XCTAssertEqual(TimeFormat.fileSize(14_300_415), "14,3 МБ")
        XCTAssertEqual(TimeFormat.fileSize(1_400_000_000), "1,4 ГБ")
        XCTAssertEqual(TimeFormat.fileSize(0), "")
    }
}

final class SeekTests: XCTestCase {
    func testSeriesAccumulates() {
        var s = SeekSeries(origin: 100)
        XCTAssertEqual(s.apply(side: .right, total: 10, duration: 1000), 110)
        XCTAssertEqual(s.apply(side: .right, total: 20, duration: 1000), 120)
        XCTAssertEqual(s.apply(side: .right, total: 30, duration: 1000), 130)
        XCTAssertEqual(s.origin, 100)
    }

    func testOtherHalfGoesBackFromCurrentTarget() {
        var s = SeekSeries(origin: 100)
        _ = s.apply(side: .right, total: 10, duration: 1000)
        _ = s.apply(side: .right, total: 20, duration: 1000)
        XCTAssertEqual(s.apply(side: .left, total: 10, duration: 1000), 110)
        XCTAssertEqual(s.apply(side: .left, total: 20, duration: 1000), 100)
    }

    func testClampsToVideo() {
        var s = SeekSeries(origin: 2)
        XCTAssertEqual(s.apply(side: .left, total: 10, duration: 4), 0)
        XCTAssertEqual(s.apply(side: .right, total: 10, duration: 4), 4)
        XCTAssertEqual(s.apply(side: .right, total: 20, duration: 4), 4)
        XCTAssertEqual(s.apply(side: .left, total: 10, duration: 4), 0)
    }

    func testReturnPoint() {
        XCTAssertFalse(ReturnPoint.shouldOffer(from: 100, to: 129))
        XCTAssertTrue(ReturnPoint.shouldOffer(from: 100, to: 130))
        XCTAssertTrue(ReturnPoint.shouldOffer(from: 100, to: 20))
    }

    func testSchedulerKeepsOneInFlightAndNewestPending() {
        var s = SeekScheduler()
        let first = SeekScheduler.Request(time: 1, exact: false)
        XCTAssertEqual(s.request(first), first)
        XCTAssertNil(s.request(.init(time: 2, exact: false)))
        XCTAssertNil(s.request(.init(time: 3, exact: false)))
        XCTAssertNil(s.request(.init(time: 3.5, exact: true)))
        XCTAssertEqual(s.finished(), .init(time: 3.5, exact: true))
        XCTAssertTrue(s.isBusy)
        XCTAssertNil(s.finished())
        XCTAssertFalse(s.isBusy)
        XCTAssertEqual(s.request(first), first)
        s.reset()
        XCTAssertFalse(s.isBusy)
        XCTAssertNil(s.pending)
    }

    func testBarPrecision() {
        var b = BarScrubber(position: 100, x: 0)
        XCTAssertEqual(b.move(x: 10, heightAboveBar: 0, width: 100, duration: 1000), 200)
        XCTAssertEqual(b.move(x: 20, heightAboveBar: 80, width: 100, duration: 1000), 250)
        XCTAssertEqual(b.move(x: 30, heightAboveBar: 200, width: 100, duration: 1000), 275)
        XCTAssertEqual(b.move(x: -10_000, heightAboveBar: 0, width: 100, duration: 1000), 0)
    }
}

final class SubtitleTests: XCTestCase {
    private func fixture(_ name: String, _ ext: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Resources"))
        return try Data(contentsOf: url)
    }

    private let expected = [
        SubtitleCue(start: 1, end: 3.5, text: "Привет, это первая реплика"),
        SubtitleCue(start: 5, end: 8, text: "Вторая реплика\nв две строки"),
        SubtitleCue(start: 50, end: 55, text: "Последняя")
    ]

    func testEncodings() throws {
        for name in ["utf8", "utf16", "cp1251", "crlf"] {
            XCTAssertEqual(SubtitleParser.parse(try fixture(name, "srt")), expected, name)
        }
    }

    func testDecoderVariants() {
        let text = "Ёж — №1 «да» …"
        let utf16le = Data([0xFF, 0xFE]) + text.utf16.reduce(into: Data()) { $0 += [UInt8($1 & 0xff), UInt8($1 >> 8)] }
        let utf16be = Data([0xFE, 0xFF]) + text.utf16.reduce(into: Data()) { $0 += [UInt8($1 >> 8), UInt8($1 & 0xff)] }
        XCTAssertEqual(SubtitleDecoder.decode(utf16le), text)
        XCTAssertEqual(SubtitleDecoder.decode(utf16be), text)
        XCTAssertEqual(SubtitleDecoder.decode(Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)), text)
        let cp1251: [UInt8] = [0xA8, 0xE6, 0x20, 0x97, 0x20, 0xB9, 0x31, 0x20, 0xAB, 0xE4, 0xE0, 0xBB, 0x20, 0x85]
        XCTAssertEqual(SubtitleDecoder.decode(Data(cp1251)), text)
        XCTAssertEqual(SubtitleDecoder.decode(Data()), "")
        // Все 256 байт разбираются без падения.
        XCTAssertEqual(SubtitleDecoder.windows1251([UInt8](0...255)).unicodeScalars.count, 256)
    }

    func testBrokenFileGivesNothing() throws {
        XCTAssertEqual(SubtitleParser.parse(try fixture("broken", "srt")), [])
        XCTAssertEqual(SubtitleParser.parse(""), [])
        XCTAssertEqual(SubtitleParser.parse("-->\n\n --> \nтекст"), [])
    }

    func testVTT() throws {
        let cues = SubtitleParser.parse(try fixture("short", "vtt"))
        XCTAssertEqual(cues, [SubtitleCue(start: 1, end: 3, text: "Короткое время")])
        let styled = "WEBVTT\n\n1\n00:00:01.500 --> 00:00:02.000 line:0\n<v Иван><c.red>a &amp; b</c></v> {\\an8}\n"
        XCTAssertEqual(SubtitleParser.parse(styled), [SubtitleCue(start: 1.5, end: 2, text: "a & b")])
    }

    func testMissingBlankLineAndOrder() {
        let text = "2\n00:00:05,000 --> 00:00:06,000\nпозже\n1\n00:00:01,000 --> 00:00:02,000\nраньше\n"
        XCTAssertEqual(SubtitleParser.parse(text).map(\.text), ["раньше", "позже"])
    }

    func testTimelineOffsetAndSearch() {
        var timeline = SubtitleTimeline(cues: expected)
        XCTAssertNil(timeline.text(at: 0.5))
        XCTAssertEqual(timeline.text(at: 2), "Привет, это первая реплика")
        XCTAssertNil(timeline.text(at: 3.5))
        XCTAssertNil(timeline.lastIndex(startingBefore: 0))
        XCTAssertEqual(timeline.lastIndex(startingBefore: 20), 1)
        XCTAssertEqual(timeline.lastIndex(startingBefore: 100), 2)
        XCTAssertEqual(timeline.search("РЕПЛИКА"), [0, 1])
        XCTAssertEqual(timeline.search("реплика в две"), [1])
        XCTAssertEqual(timeline.search("нет такого"), [])
        XCTAssertEqual(timeline.search(" "), [0, 1, 2])
        timeline.offset = 2
        XCTAssertNil(timeline.text(at: 2))
        XCTAssertEqual(timeline.text(at: 3.1), "Привет, это первая реплика")
        XCTAssertEqual(timeline.start(of: 0), 3)
    }
}

final class ReplayTests: XCTestCase {
    private let timeline = SubtitleTimeline(cues: [
        SubtitleCue(start: 10, end: 12, text: "a"),
        SubtitleCue(start: 20, end: 24, text: "b"),
        SubtitleCue(start: 30, end: 31, text: "c")
    ])

    func testWithoutSubtitlesGoesTenSecondsBack() {
        let first = Replay.plan(position: 100, timeline: nil, previous: nil)
        XCTAssertEqual(first, ReplayPlan(cueIndex: nil, start: 90, end: 100))
        let second = Replay.plan(position: 92, timeline: nil, previous: first)
        XCTAssertEqual(second, ReplayPlan(cueIndex: nil, start: 80, end: 100))
        XCTAssertEqual(Replay.plan(position: 3, timeline: nil, previous: nil).start, 0)
    }

    func testBetweenLinesThenOneMoreBack() {
        let first = Replay.plan(position: 27, timeline: timeline, previous: nil)
        XCTAssertEqual(first, ReplayPlan(cueIndex: 1, start: 20, end: 27))
        let second = Replay.plan(position: 21, timeline: timeline, previous: first)
        XCTAssertEqual(second, ReplayPlan(cueIndex: 0, start: 10, end: 27))
        let third = Replay.plan(position: 11, timeline: timeline, previous: second)
        XCTAssertEqual(third.cueIndex, 0)
    }

    func testInsideALineAndJustStarted() {
        XCTAssertEqual(Replay.plan(position: 22, timeline: timeline, previous: nil),
                       ReplayPlan(cueIndex: 1, start: 20, end: 24))
        XCTAssertEqual(Replay.plan(position: 30.2, timeline: timeline, previous: nil).cueIndex, 1)
        XCTAssertEqual(Replay.plan(position: 100, timeline: timeline, previous: nil).cueIndex, 2)
    }

    func testBeforeFirstLine() {
        XCTAssertEqual(Replay.plan(position: 8, timeline: timeline, previous: nil),
                       ReplayPlan(cueIndex: nil, start: 0, end: 8))
    }

    func testEndAndLeaving() {
        let plan = ReplayPlan(cueIndex: 1, start: 20, end: 27)
        XCTAssertFalse(Replay.isFinished(plan, position: 26.9))
        XCTAssertTrue(Replay.isFinished(plan, position: 27))
        XCTAssertFalse(Replay.wasLeft(plan, position: 19))
        XCTAssertTrue(Replay.wasLeft(plan, position: 5))
        XCTAssertTrue(Replay.wasLeft(plan, position: 60))
    }
}

final class PlaybackRulesTests: XCTestCase {
    func testResume() {
        XCTAssertNil(ResumeRules.resumePosition(saved: 10, duration: 600))
        XCTAssertEqual(ResumeRules.resumePosition(saved: 11, duration: 600), 11)
        XCTAssertNil(ResumeRules.resumePosition(saved: 585, duration: 600))
        XCTAssertNil(ResumeRules.resumePosition(saved: 5700, duration: 6000))
        XCTAssertEqual(ResumeRules.resumePosition(saved: 5600, duration: 6000), 5600)
        XCTAssertNil(ResumeRules.resumePosition(saved: 100, duration: 0))
        XCTAssertNil(ResumeRules.resumePosition(saved: .nan, duration: 600))
    }

    func testWatched() {
        XCTAssertTrue(ResumeRules.isWatched(position: 586, duration: 600))
        XCTAssertFalse(ResumeRules.isWatched(position: 500, duration: 600))
        XCTAssertFalse(ResumeRules.isWatched(position: 1, duration: 4))
        XCTAssertTrue(ResumeRules.isWatched(position: 3.9, duration: 4))
        XCTAssertFalse(ResumeRules.isWatched(position: 0, duration: 0))
    }

    func testSpeed() {
        XCTAssertEqual(SpeedRules.snap(1.27), 1.25)
        XCTAssertEqual(SpeedRules.snap(1.28), 1.3)
        XCTAssertEqual(SpeedRules.snap(0), 0.25)
        XCTAssertEqual(SpeedRules.snap(9), 4)
        XCTAssertEqual(SpeedRules.snap(.nan), 1)
    }

    func testABLoop() {
        var loop = ABLoop()
        XCTAssertFalse(loop.setB(10))
        loop.setA(10)
        XCTAssertFalse(loop.setB(10.5))
        XCTAssertTrue(loop.setB(20))
        XCTAssertNil(loop.jumpTarget(position: 19))
        XCTAssertEqual(loop.jumpTarget(position: 20), 10)
        loop.setA(30)
        XCTAssertFalse(loop.isComplete)
        loop.clear()
        XCTAssertNil(loop.a)
    }
}

final class EpisodeTests: XCTestCase {
    private func queue(_ names: [String], current: Int) -> PlayQueue {
        PlayQueue.around("\(current)", in: names.enumerated().map { QueueItem(id: "\($0.offset)", name: $0.element) })
    }

    func testNaturalOrder() {
        let sorted = ["Серия 10", "Серия 2", "серия 1", "Серия 02a"].sorted(by: NaturalOrder.less)
        XCTAssertEqual(sorted, ["серия 1", "Серия 2", "Серия 02a", "Серия 10"])
        XCTAssertFalse(NaturalOrder.less("a", "a"))
    }

    func testMarkers() {
        XCTAssertEqual(Episodes.parse("Show.S01E02.1080p.mkv"), EpisodeKey(series: "show", season: 1, episode: 2))
        XCTAssertEqual(Episodes.parse("Show s2 e10 title.mp4")?.episode, 10)
        XCTAssertEqual(Episodes.parse("Сериал 1x03.mp4"), EpisodeKey(series: "сериал", season: 1, episode: 3))
        XCTAssertEqual(Episodes.parse("Сваты 03 серия.mp4"), EpisodeKey(series: "сваты", season: 0, episode: 3))
        XCTAssertEqual(Episodes.parse("Серия 01 [1080p] #1 100% & финал?.mp4"), EpisodeKey(series: "", season: 0, episode: 1))
        XCTAssertEqual(Episodes.parse("01 - Начало.mp4"), EpisodeKey(series: "", season: 0, episode: 1))
        XCTAssertEqual(Episodes.parse("Anime - 07 (1080p x265 10bit AAC 2.0).mp4")?.episode, 7)
    }

    func testYearAndResolutionAreNotNumbers() {
        XCTAssertNil(Episodes.parse("Матрица 1999.mp4"))
        XCTAssertNil(Episodes.parse("Фильм (2021) 2160p 4K H.264 DDP5.1.mp4"))
        XCTAssertNil(Episodes.parse("trip 720p.mp4"))
        XCTAssertNil(Episodes.parse("IMG_0012.MOV"))
        XCTAssertNil(Episodes.parse("IMG_012.MOV"))
        XCTAssertNil(Episodes.parse("12 разгневанных мужчин.mp4").flatMap { $0.series.isEmpty ? $0 : nil })
    }

    func testSeriesOrderIgnoresListOrder() {
        let names = ["Шоу S01E10.mp4", "Фильм.mp4", "Шоу S01E02.mp4", "Шоу S02E01.mp4", "Шоу S01E01.mp4"]
        let q = queue(names, current: 2)
        XCTAssertTrue(q.isSeries)
        XCTAssertEqual(q.previous, "4")
        XCTAssertEqual(q.next, "0")
        XCTAssertEqual(queue(names, current: 0).next, "3")
        XCTAssertNil(queue(names, current: 3).next)
    }

    func testPlainNumberedNames() {
        let names = ["10.mp4", "2.mp4", "1.mp4"]
        let q = queue(names, current: 1)
        XCTAssertTrue(q.isSeries)
        XCTAssertEqual(q.next, "0")
        XCTAssertEqual(q.previous, "2")
    }

    func testNotASeriesUsesListOrder() {
        let names = ["Отпуск.mp4", "Кот 2019.mp4", "Кот 2020.mp4"]
        let q = queue(names, current: 1)
        XCTAssertFalse(q.isSeries)
        XCTAssertEqual(q.previous, "0")
        XCTAssertEqual(q.next, "2")
        XCTAssertNil(queue(["Шоу 01.mp4"], current: 0).next)
        XCTAssertFalse(queue(["Шоу 01.mp4"], current: 0).isSeries)
        XCTAssertNil(PlayQueue.around("нет", in: []).next)
    }

    func testAutoAdvanceStopsAfterThree() {
        var a = AutoAdvance()
        for _ in 0..<3 {
            XCTAssertTrue(a.allowsCountdown)
            a.advancedAutomatically()
        }
        XCTAssertFalse(a.allowsCountdown)
        a.userTouched()
        XCTAssertTrue(a.allowsCountdown)
    }

    func testLibrarySort() {
        let old = LibrarySort.Entry(name: "b 10", date: Date(timeIntervalSince1970: 0), size: 5, duration: 1)
        let new = LibrarySort.Entry(name: "b 2", date: Date(timeIntervalSince1970: 100), size: 1, duration: 9)
        XCTAssertTrue(LibrarySort.date.less(new, old))
        XCTAssertTrue(LibrarySort.name.less(new, old))
        XCTAssertTrue(LibrarySort.size.less(old, new))
        XCTAssertTrue(LibrarySort.duration.less(new, old))
    }
}

final class PanelTests: XCTestCase {
    func testHidesByItselfOnlyWhilePlaying() {
        var p = PanelVisibility()
        p.show(now: 0)
        XCTAssertFalse(p.tick(now: 100), "на паузе не прячется")
        p.setPlaying(true, now: 100)
        XCTAssertFalse(p.tick(now: 102.9))
        XCTAssertTrue(p.tick(now: 103))
        XCTAssertFalse(p.isVisible)
    }

    func testManualTapHidesOnPauseToo() {
        var p = PanelVisibility()
        p.toggle(now: 0)
        XCTAssertTrue(p.isVisible)
        p.toggle(now: 1)
        XCTAssertFalse(p.isVisible)
        p.setPlaying(true, now: 2)
        p.setPlaying(false, now: 3)
        XCTAssertFalse(p.isVisible, "пауза сама панель не открывает")
    }

    func testInteractionHoldAndAssistive() {
        var p = PanelVisibility()
        p.setPlaying(true, now: 0)
        p.show(now: 0)
        p.interaction(now: 2)
        XCTAssertFalse(p.tick(now: 4))
        p.hold()
        XCTAssertFalse(p.tick(now: 100))
        p.release(now: 100)
        XCTAssertTrue(p.tick(now: 103))
        p.setAssistive(true, now: 104)
        p.show(now: 104)
        XCTAssertFalse(p.tick(now: 1000))
        p.setAssistive(false, now: 1000)
        XCTAssertTrue(p.tick(now: 1003))
    }

    func testPriorityOrder() {
        XCTAssertEqual(BannerKind.allCases.sorted(),
                       [.error, .introEnd, .skipIntro, .returnPoint, .sleptAfter, .recap, .resumed, .hint])
    }

    func testOneBannerByPriority() {
        var b = BannerBoard()
        b.post(.hint, duration: 5, now: 0)
        XCTAssertEqual(b.current, .hint)
        b.post(.resumed, duration: 5, now: 0)
        XCTAssertEqual(b.current, .resumed)
        b.post(.recap, duration: nil, now: 0)
        XCTAssertEqual(b.current, .recap)
        b.post(.sleptAfter, duration: nil, now: 0)
        XCTAssertEqual(b.current, .sleptAfter)
        b.post(.returnPoint, duration: 6, now: 1)
        XCTAssertEqual(b.current, .returnPoint)
        b.post(.skipIntro, duration: nil, now: 1)
        XCTAssertEqual(b.current, .skipIntro)
        b.post(.error, duration: nil, now: 1)
        XCTAssertEqual(b.current, .error)
        b.remove(.error, now: 2)
        b.remove(.skipIntro, now: 2)
        XCTAssertEqual(b.current, .returnPoint)
    }

    func testDurationCountsFromWhenShown() {
        var b = BannerBoard()
        b.post(.recap, duration: nil, now: 0)
        b.post(.resumed, duration: 5, now: 0)
        b.update(now: 20)
        b.remove(.recap, now: 20)
        XCTAssertEqual(b.current, .resumed)
        b.update(now: 24.9)
        XCTAssertEqual(b.current, .resumed)
        b.update(now: 25)
        XCTAssertNil(b.current)
    }

    func testStaleBannerIsDropped() {
        var b = BannerBoard()
        b.post(.recap, duration: nil, now: 0)
        b.post(.resumed, duration: 5, now: 0)
        b.update(now: 31)
        b.remove(.recap, now: 31)
        XCTAssertNil(b.current)
    }

    func testOneHintPerLaunch() {
        var h = HintBudget()
        XCTAssertFalse(h.claim("map", alreadyShown: ["map"]))
        XCTAssertTrue(h.claim("replay", alreadyShown: ["map"]))
        XCTAssertFalse(h.claim("lock", alreadyShown: []))
    }
}

final class FeatureTests: XCTestCase {
    func testIntro() {
        XCTAssertNil(IntroMarker(start: 10, end: 11))
        XCTAssertNil(IntroMarker(start: -1, end: 20))
        let m = IntroMarker(start: 10, end: 70)
        XCTAssertEqual(m?.contains(10), true)
        XCTAssertEqual(m?.contains(69.5), false)
        var skipper = IntroSkipper()
        XCTAssertNil(skipper.autoSkipTarget(marker: m, position: 20, enabled: false))
        XCTAssertNil(skipper.autoSkipTarget(marker: m, position: 5, enabled: true))
        XCTAssertEqual(skipper.autoSkipTarget(marker: m, position: 10, enabled: true), 70)
        XCTAssertNil(skipper.autoSkipTarget(marker: m, position: 20, enabled: true))
    }

    func testSleepTimer() {
        var t = SleepTimer()
        XCTAssertNil(t.remaining(now: 0, videoLeft: 100))
        t.set(.minutes(15), now: 0)
        XCTAssertEqual(t.remaining(now: 600, videoLeft: 100), 300)
        XCTAssertEqual(t.remaining(now: 2000, videoLeft: 100), 0)
        XCTAssertEqual(SleepTimer.fade(remaining: 120), 1)
        XCTAssertEqual(SleepTimer.fade(remaining: 30), 0.5)
        XCTAssertEqual(SleepTimer.fade(remaining: 0), 0)
        t.extend(now: 890)
        XCTAssertEqual(t.remaining(now: 890, videoLeft: 100), 900)
        t.set(.endOfVideo, now: 0)
        XCTAssertEqual(t.remaining(now: 5, videoLeft: 42), 42)
        XCTAssertNil(t.remaining(now: 5, videoLeft: .infinity))
        t.set(.off, now: 0)
        XCTAssertFalse(t.isOn)
    }

    func testSleepMemory() {
        XCTAssertEqual(SleepMemory.sleptAfter(lastAction: 2590, stoppedAt: 3000), 2590)
        XCTAssertNil(SleepMemory.sleptAfter(lastAction: 2990, stoppedAt: 3000))
    }

    func testShake() {
        var s = ShakeDetector()
        XCTAssertFalse(s.feed(x: 0, y: 0, z: -1, time: 0))
        XCTAssertFalse(s.feed(x: 2.5, y: 0, z: 0, time: 1))
        XCTAssertFalse(s.feed(x: 2.5, y: 0, z: 0, time: 1.02), "один толчок в двух замерах")
        XCTAssertTrue(s.feed(x: -2.5, y: 0, z: 0, time: 1.3))
        XCTAssertFalse(s.feed(x: 2.5, y: 0, z: 0, time: 5))
        XCTAssertFalse(s.feed(x: 2.5, y: 0, z: 0, time: 7))
    }

    func testRecap() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let twoDaysAgo = now.addingTimeInterval(-2 * 86_400)
        XCTAssertTrue(Recap.shouldOffer(lastOpened: twoDaysAgo, now: now, resumePosition: 600))
        XCTAssertFalse(Recap.shouldOffer(lastOpened: now.addingTimeInterval(-3600), now: now, resumePosition: 600))
        XCTAssertFalse(Recap.shouldOffer(lastOpened: nil, now: now, resumePosition: 600))
        XCTAssertFalse(Recap.shouldOffer(lastOpened: twoDaysAgo, now: now, resumePosition: nil))
        XCTAssertEqual(Recap.times(before: 600), [300, 350, 400, 450, 500, 550])
        XCTAssertEqual(Recap.times(before: 60).first, 0)
        XCTAssertEqual(Recap.times(before: 0), [])
    }

    func testFrameMap() {
        XCTAssertEqual(FrameMap.times(duration: 120, count: 12).first, 5)
        XCTAssertEqual(FrameMap.times(duration: 120, count: 12).count, 12)
        XCTAssertEqual(FrameMap.times(duration: 0, count: 12), [])
        XCTAssertEqual(FrameMap.density(after: 24, pinchScale: 1.5), 12)
        XCTAssertEqual(FrameMap.density(after: 24, pinchScale: 0.5), 48)
        XCTAssertEqual(FrameMap.density(after: 48, pinchScale: 0.5), 48)
        XCTAssertEqual(FrameMap.density(after: 12, pinchScale: 1.1), 12)
        XCTAssertEqual(FrameMap.index(of: 119.9, duration: 120, count: 12), 11)
        XCTAssertEqual(FrameMap.index(of: 120, duration: 120, count: 12), 11)
    }
}

final class ZoomTests: XCTestCase {
    func testFill() {
        XCTAssertEqual(Zoom.fillScale(videoWidth: 1920, videoHeight: 1080, viewWidth: 1920, viewHeight: 1080), 1)
        XCTAssertEqual(Zoom.fillScale(videoWidth: 1600, videoHeight: 900, viewWidth: 2000, viewHeight: 900), 1.25)
        XCTAssertEqual(Zoom.fillScale(videoWidth: 0, videoHeight: 0, viewWidth: 100, viewHeight: 100), 1)
    }

    func testPinchClampsAndSnaps() {
        var z = Zoom()
        z.begin()
        z.apply(scale: 10, dx: 10_000, dy: -10_000, fittedWidth: 800, fittedHeight: 400, viewWidth: 900, viewHeight: 400)
        XCTAssertEqual(z.scale, 4)
        XCTAssertEqual(z.offsetX, 1150)
        XCTAssertEqual(z.offsetY, -600)
        z.begin()
        z.apply(scale: 0.01, dx: 0, dy: 0, fittedWidth: 800, fittedHeight: 400, viewWidth: 900, viewHeight: 400)
        XCTAssertEqual(z.scale, 1)
        XCTAssertEqual(z.offsetX, 0)
        z.begin()
        z.apply(scale: 1.15, dx: 0, dy: 0, fittedWidth: 800, fittedHeight: 400, viewWidth: 900, viewHeight: 400)
        z.end(fillScale: 1.125)
        XCTAssertEqual(z.scale, 1.125)
    }
}

final class AudioTests: XCTestCase {
    func testSilence() {
        var d = SilenceDetector()
        let loud: Float = 0.2, quiet: Float = 0.001
        for _ in 0..<20 { d.append(rms: loud) }   // 0...1 с
        for _ in 0..<40 { d.append(rms: quiet) }  // 1...3 с
        for _ in 0..<20 { d.append(rms: loud) }   // 3...4 с
        for _ in 0..<10 { d.append(rms: 0) }      // 4...4,5 с: слишком коротко
        for _ in 0..<20 { d.append(rms: loud) }
        for _ in 0..<40 { d.append(rms: quiet) }  // тишина до конца
        let spans = d.finish()
        XCTAssertEqual(spans.count, 2)
        XCTAssertEqual(spans[0].start, 1.15, accuracy: 0.001)
        XCTAssertEqual(spans[0].end, 2.85, accuracy: 0.001)
        XCTAssertEqual(SilenceSkip.span(at: 2, in: spans), spans[0])
        XCTAssertNil(SilenceSkip.span(at: 0.5, in: spans))
        XCTAssertNil(SilenceSkip.span(at: 2.7, in: spans))
        XCTAssertNil(SilenceSkip.span(at: 100, in: spans))
        XCTAssertNil(SilenceSkip.span(at: 1, in: []))
    }

    func testCompressorRaisesQuietAndLimitsLoud() {
        var c = NightCompressor(sampleRate: 48_000)
        var quietGain: Float = 0
        for _ in 0..<48_000 { quietGain = c.gain(peak: 0.01) }
        XCTAssertEqual(quietGain, pow(10, NightCompressor.makeupDb / 20), accuracy: 0.01)
        var loudGain: Float = 0
        for _ in 0..<48_000 { loudGain = c.gain(peak: 0.9) }
        XCTAssertLessThan(loudGain, 1)
        for sample in [Float(1), 5, 0.99, 0, .nan, .infinity] {
            let out = c.gain(peak: sample)
            XCTAssertTrue(out.isFinite)
            if sample.isFinite { XCTAssertLessThanOrEqual(sample * out, NightCompressor.ceiling + 0.0001) }
        }
    }
}

final class MediaAndStoreTests: XCTestCase {
    func testNameSearch() {
        XCTAssertTrue(NameSearch.matches("Сериал", query: ""))
        XCTAssertTrue(NameSearch.matches("Сериал", query: "  "))
        XCTAssertTrue(NameSearch.matches("Сериал", query: " сер "))
        XCTAssertFalse(NameSearch.matches("Сериал", query: "яяя"))
    }

    func testMediaSupport() {
        XCTAssertTrue(MediaSupport.isVideo(fileName: "a.MP4"))
        XCTAssertTrue(MediaSupport.isVideo(fileName: "a.mkv"))
        XCTAssertFalse(MediaSupport.isVideo(fileName: "a.srt"))
        XCTAssertNil(MediaSupport.refusal(fileName: "a.mov"))
        XCTAssertNil(MediaSupport.refusal(fileName: "без расширения"))
        XCTAssertEqual(MediaSupport.refusal(fileName: "a.mkv"), "iPhone и iPad не открывают формат MKV. Подойдут MP4, MOV и M4V.")
    }

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("watch.json")
    }

    func testStoreRoundTrip() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = WatchStore(url: url)
        XCTAssertTrue(store.isNew("a"))
        store.update("a") {
            $0.position = 30
            $0.duration = 100
            $0.lastOpened = Date(timeIntervalSince1970: 5)
            $0.bookmarks = [1, 2]
        }
        store.setIntro(IntroMarker(start: 1, end: 60), folder: "f")
        store.markHint("map")
        store.save()
        let again = WatchStore(url: url)
        XCTAssertEqual(again.data, store.data)
        XCTAssertFalse(again.isNew("a"))
        XCTAssertEqual(again.state("a").progress, 0.3, accuracy: 0.0001)
    }

    func testBrokenAndOldFiles() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("мусор".utf8).write(to: url)
        XCTAssertEqual(WatchStore(url: url).data, WatchData())
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.appendingPathExtension("bad").path))
        try Data(#"{"videos":{"a":{"position":5}}}"#.utf8).write(to: url)
        XCTAssertEqual(WatchStore(url: url).state("a").position, 5)
    }
}
