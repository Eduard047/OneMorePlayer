import SwiftUI
import UIKit
import PlayerCore

/// Всё, что делает экран плеера. Движок спрятан за PlayerEngine.
@MainActor
final class PlayerModel: ObservableObject {
    let app: AppModel
    let engine: PlayerEngine
    let request: PlayRequest
    var settings: AppSettings { app.settings }
    var store: WatchStore { app.store }
    let pip = PictureInPicture()
    let shake = ShakeMonitor()
    let nowPlaying = NowPlayingController()

    // MARK: состояние экрана

    @Published var item: VideoItem
    @Published var position = 0.0
    @Published var duration = 0.0
    @Published var isPlaying = false
    @Published var isLoading = true
    @Published var videoSize = CGSize.zero
    @Published var panel = PanelVisibility()
    @Published var banners = BannerBoard()
    @Published var queue: PlayQueue
    @Published var nextCard: NextCard?
    /// Высота видео, когда оно занимает не весь экран (сгиб поперёк).
    var videoAreaHeight: Double?
    @Published var sheet: PlayerSheet? {
        didSet { sheetChanged(from: oldValue) }
    }
    @Published var locked = false
    @Published var unlockVisible = false
    @Published var zoom = Zoom()
    @Published var seekBadge: SeekBadge?
    @Published var scrubText: String?
    @Published var levelHUD: LevelHUD?
    @Published var holdSpeed: Double?
    @Published var flashText: String?
    @Published var errorText = ""
    @Published var hintText = ""
    @Published var recapFrames: [RecapFrame] = []
    /// Подсказка о «Напомнить, что было»: внутри самой плашки, другого места в этот момент нет.
    @Published var recapHint = ""
    /// Три главных жеста над самым первым видео.
    @Published var guideVisible = false
    var returnTarget = 0.0
    var sleptTarget = 0.0
    var resumedFrom = 0.0

    // MARK: звук и субтитры

    @Published var trackList = TrackList()
    @Published var timeline: SubtitleTimeline?
    @Published var externalSubtitlesOn = false
    @Published var subtitleText: String?
    /// Реплика встроенной дорожки от второго движка.
    @Published var embeddedText: String?
    var captionStyle = SystemCaptionStyle.current()
    @Published var replay: ReplayPlan?
    var replayEnabledEmbedded = false
    /// Выбранное рукой для этой папки.
    @Published var folderMemory = FolderMemory()
    /// Выбрано рукой в этом видео: память папки и найденный файл это не перебивают.
    var audioChosen = false
    var subtitlesChosen = false

    // MARK: фишки

    @Published var abLoop = ABLoop()
    @Published var bookmarks: [Double] = []
    /// Удалённая закладка: несколько секунд её можно вернуть на прежнее место.
    @Published var deletedBookmark: Double?
    var deletedBookmarkEnd = 0.0
    @Published var intro: IntroMarker?
    @Published var pendingIntroStart: Double?
    var introSkipper = IntroSkipper()
    @Published var sleep = SleepTimer()
    @Published var sleepRemaining: Double?
    var lastAction = LastAction()
    var barDragOwner = DragOwner()
    /// Паузу попросили, пока видео открывалось: самому не начинать.
    var pauseRequested = false
    @Published var silenceState = SilenceState.off
    @Published var skippedSeconds = 0.0
    var silentSpans: [TimeSpan] = []
    var silenceTask: Task<Void, Never>?
    @Published var clipState = ClipState.idle
    var mapFrames: FrameProvider?

    // MARK: внутреннее

    var gestures = GestureEngine(width: 1, height: 1)
    var safeInsets = EdgeInsetsValue(left: 0, right: 0, top: 0, bottom: 0)
    var gestureTimer: Timer?
    var series: SeekSeries?
    var scrub: (origin: Double, target: Double, wasPlaying: Bool, cancelled: Bool)?
    var barScrub: (scrubber: BarScrubber, origin: Double, wasPlaying: Bool)?
    var levelStartValue = 0.0
    var userVolume = 1.0
    var originalBrightness: CGFloat?
    var chosenBrightness: CGFloat?
    var userOrientation: UIInterfaceOrientationMask?
    var autoAdvance = AutoAdvance()
    var countdownEnd = 0.0
    var observers: [NSObjectProtocol] = []
    var inBackground = false
    var pausedAt = 0.0
    var resumeAfterInterruption = false
    var rewind = PauseRewind()
    /// Пока продолжение не доехало, сохранённое место не переписывается.
    var resumeGate = ResumeGate()
    /// Часы для длины паузы: идут и пока устройство спит (systemUptime стоит).
    var wallClock: () -> Double = { Date().timeIntervalSinceReferenceDate }

    private var ticker: Timer?
    private var loadTask: Task<Void, Never>?
    /// Новое видео ещё не отдано движку: в нём пока прежнее.
    private var awaitingLoad = false
    /// Растёт при смене видео: поздние ответы прошлого отбрасываются.
    private(set) var generation = 0
    private var stateAtOpen = VideoState()
    private var lastSave = 0.0
    private var badgeEnd = 0.0
    private var flashEnd = 0.0
    var unlockEnd = 0.0
    /// Подсказка ждёт, пока закроют шторку: из-под неё её не видно.
    private var hintWaiting = false
    private var started = false
    private(set) var closed = false
    /// Видео не открылось: на панели остаются только «назад», название и «ещё».
    @Published private(set) var failed = false

    var now: Double { ProcessInfo.processInfo.systemUptime }

    var folderKey: String? { request.folderKey }

    /// Папка, для которой запоминается выбор. «Фото» целиком и список отдельных файлов не папки.
    var memoryKey: String? {
        guard let folderKey, folderKey != VideoItem.photosFolderKey, folderKey != "files" else { return nil }
        return folderKey
    }

    /// Своя скорость папки, а где её нет, общая.
    var baseSpeed: Double {
        folderMemory.speed.map(SpeedRules.snap) ?? settings.speed
    }

    /// false, если приложение ушло с экрана, а фон выключен.
    var mayPlayNow: Bool {
        HiddenRules.mayPlay(hidden: inBackground, backgroundAllowed: settings.background,
                            pictureInPicture: pip.isActive)
    }

    var effectiveSpeed: Double {
        holdSpeed ?? (replay != nil ? Replay.speed : baseSpeed)
    }

    init(app: AppModel, request: PlayRequest, engine: PlayerEngine? = nil) {
        self.app = app
        self.request = request
        self.engine = engine ?? SwitchingEngine()
        self.item = request.item
        self.queue = PlayQueue.around(request.item.id, in: request.queue.map { QueueItem(id: $0.id, name: $0.name) })
    }

    // MARK: жизнь экрана

    func start() {
        guard !started else { return }
        started = true
        AudioSessionControl.activate()
        engine.onEvent = { [weak self] event in self?.handle(event) }
        observeSystem()
        nowPlaying.start(self, step: settings.step)
        shake.onShake = { [weak self] in self?.extendSleepIfFading() }
        pip.onStop = { [weak self] in self?.pictureInPictureStopped() }
        pip.onFailed = { [weak self] in self?.flash(String(localized: "Не получилось включить «картинку в картинке»"), seconds: 3) }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        open(request.item)
    }

    func close() {
        guard started, !closed else { return }
        closed = true
        leaveCurrent()
        generation += 1
        ticker?.invalidate()
        gestureTimer?.invalidate()
        shake.stop()
        nowPlaying.stop()
        pip.shutdown()
        engine.onEvent = nil
        engine.shutdown()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        restoreBrightness()
        UIApplication.shared.isIdleTimerDisabled = false
        AudioSessionControl.deactivate()
        Orientation.unlock()
        app.storeChanged()
    }

    /// Сохранить и прервать всё, что относится к текущему видео.
    private func leaveCurrent() {
        cancelGestures()
        endBarScrub()
        settleLastAction()
        save()
        // После сохранения: пока видео было открыто, с другого устройства могли прийти новости.
        store.hold(nil)
        loadTask?.cancel()
        silenceTask?.cancel()
        mapFrames?.cancel()
        mapFrames = nil
    }

    func open(_ new: VideoItem) {
        leaveCurrent()
        generation += 1
        let current = generation

        item = new
        queue = PlayQueue.around(new.id, in: request.queue.map { QueueItem(id: $0.id, name: $0.name) })
        stateAtOpen = store.state(new.id)
        failed = false
        isLoading = true
        duration = 0
        position = 0
        videoSize = .zero
        // Прежнее видео не должно звучать, пока грузится новое.
        engine.pause()
        // После паузы выше: прежнее видео к новому не относится.
        rewind.reset()
        resumeGate = ResumeGate()
        folderMemory = memoryKey.map { store.folderMemory($0) } ?? FolderMemory()
        audioChosen = false
        subtitlesChosen = false
        guideVisible = false
        hintWaiting = false
        nextCard = nil
        banners.removeAll()
        recapFrames = []
        recapHint = ""
        pauseRequested = false
        // Карта и реплики прошлого видео к новому не относятся.
        if sheet == .frameMap || sheet == .lineSearch { sheet = nil }
        nowPlaying.setArtwork(nil)
        loadArtwork(new, current)
        series = nil
        seekBadge = nil
        zoom.reset()
        trackList = TrackList()
        timeline = nil
        externalSubtitlesOn = false
        subtitleText = nil
        embeddedText = nil
        replay = nil
        replayEnabledEmbedded = false
        abLoop.clear()
        bookmarks = stateAtOpen.bookmarks
        intro = folderKey.flatMap { store.intro(folder: $0) }
        introSkipper = IntroSkipper()
        pendingIntroStart = nil
        deletedBookmark = nil
        silentSpans = []
        skippedSeconds = 0
        silenceState = .off
        clipState = .idle

        awaitingLoad = true
        loadTask = Task {
            do {
                let source = try await LibraryModel.mediaSource(for: new)
                let content = await LibraryModel.contentKey(for: new)
                guard current == generation, !Task.isCancelled else { return }
                // До загрузки: место и отметки берутся из записи этого содержимого.
                adopt(content, for: new)
                awaitingLoad = false
                engine.load(source)
            } catch {
                guard current == generation else { return }
                // Прежнее видео не должно остаться под сообщением об ошибке.
                engine.unload()
                showError(error.localizedDescription)
            }
        }
    }

    private func adopt(_ content: String?, for video: VideoItem) {
        // Библиотека перерисуется при закрытии плеера.
        if store.identify(video.id, content: content) { store.save() }
        stateAtOpen = store.state(video.id)
        bookmarks = stateAtOpen.bookmarks
    }

    /// Картинка для экрана блокировки и пункта управления.
    private func loadArtwork(_ video: VideoItem, _ current: Int) {
        Task {
            let image = await ThumbnailLoader.shared.thumbnail(for: video)
            guard current == generation, !closed, let image else { return }
            nowPlaying.setArtwork(image)
            updateNowPlaying()
        }
    }

    func showError(_ text: String) {
        guideVisible = false
        failed = true
        isLoading = false
        errorText = text
        post(.error, duration: nil)
        mutatePanel { $0.show(now: now) }
    }

    // MARK: события движка

    private func handle(_ event: EngineEvent) {
        // Поздняя готовность или размер прежнего видео не должны достаться новому.
        if awaitingLoad {
            guard case .playingChanged = event else { return }
            // «Пуск» во время загрузки не должен включить прежнее видео.
            if engine.isPlaying { engine.pause() }
        }
        switch event {
        case .ready(let d, let size): ready(duration: d, size: size)
        case .sizeChanged(let size):
            videoSize = size
            applyOrientation()
            applyFolderZoom()
        case .time: timeChanged()
        case .subtitle(let text):
            embeddedText = text
            updateSubtitle(engine.currentTime)
        case .playingChanged: playingChanged()
        case .ended: ended()
        case .warning(let text): flash(text, seconds: 4)
        case .failed(let text): showError(text)
        }
    }

    private func ready(duration d: Double, size: CGSize) {
        isLoading = false
        duration = d
        videoSize = size
        engine.speed = effectiveSpeed
        engine.volume = userVolume
        engine.setBackgroundPlayback(settings.background)
        // Новости из iCloud, пришедшие во время загрузки, ещё годятся; после готовности место не прыгает.
        stateAtOpen = store.state(item.id)
        bookmarks = stateAtOpen.bookmarks
        store.hold(item.id)
        pip.attach(engine.pictureInPictureLayer)

        let resume = ResumeRules.resumePosition(saved: stateAtOpen.position, duration: d)
        resumeGate = ResumeGate(target: resume ?? 0)
        if let resume {
            engine.seek(to: resume, exact: true)
            position = resume
            resumedFrom = resume
            post(.resumed, duration: 5)
        }
        if settings.sleepDetect, let slept = stateAtOpen.sleptAfter, slept < d {
            sleptTarget = slept
            post(.sleptAfter, duration: 15)
            store.update(item.id) { $0.sleptAfter = nil }
        }
        if settings.recap, let resume,
           Recap.shouldOffer(lastOpened: stateAtOpen.lastOpened, now: Date(), resumePosition: resume) {
            loadRecap(before: resume)
        }
        store.update(item.id) {
            $0.lastOpened = Date()
            $0.duration = d
        }
        store.save()

        if !UITestSupport.startPaused && !pauseRequested && mayPlayNow { engine.play() }
        mutatePanel { $0.show(now: now) }
        applyOrientation()
        applyFolderZoom()
        showGuideIfDue()
        loadTracksAndSubtitles()
        if settings.nightSound { applyNightSound() }
        if settings.skipSilence { startSilenceAnalysis() }
        updateNowPlaying()
        hint("replay", String(localized: "Не расслышали? Коснитесь экрана двумя пальцами"))
    }

    private func playingChanged() {
        let playing = engine.isPlaying
        guard playing != isPlaying else {
            updateNowPlaying()
            return
        }
        isPlaying = playing
        if !playing {
            pausedAt = now
            rewind.paused(position: engine.currentTime, now: wallClock(), byOutside: false)
            save()
        } else if let target = rewind.resumed(position: engine.currentTime, now: wallClock()) {
            engine.seek(to: target, exact: true)
            position = target
        }
        UIApplication.shared.isIdleTimerDisabled = playing
        mutatePanel { $0.setPlaying(playing, now: now) }
        updateNowPlaying()
    }

    private func timeChanged() {
        guard duration > 0 else { return }
        let time = engine.currentTime
        if time != position { position = time }
        observeResume(time)

        if let target = abLoop.jumpTarget(position: time, duration: duration,
                                          stopAtEnd: sleep.mode == .endOfVideo), scrub == nil, barScrub == nil {
            engine.seek(to: target, exact: true)
        }
        updateReplay(time)
        updateIntro(time)
        updateSubtitle(time)
        skipSilenceIfNeeded(time)
        if isPlaying && now - lastSave >= ResumeRules.saveEvery { save(periodic: true) }
    }

    private func ended() {
        guideVisible = false
        resumeGate.userMoved()
        endReplay()
        // «До конца видео» важнее повтора: и отрезка, и всего видео.
        if sleep.mode != .endOfVideo, abLoop.isComplete, let a = abLoop.a {
            engine.seek(to: a, exact: true)
            engine.play()
            return
        }
        position = duration
        save()
        if sleep.mode == .endOfVideo {
            expireSleep()
            return
        }
        switch settings.endAction {
        case .repeatOne:
            engine.seek(to: 0, exact: true)
            engine.play()
        case .stop:
            mutatePanel { $0.show(now: now) }
        case .next:
            guard let id = queue.next, let next = request.queue.first(where: { $0.id == id }) else {
                mutatePanel { $0.show(now: now) }
                return
            }
            // Ушёл, а фон выключен: карточка ждёт без отсчёта.
            let countdown = queue.isSeries && autoAdvance.allowsCountdown && mayPlayNow
            nextCard = NextCard(itemID: id, name: next.name,
                                secondsLeft: countdown ? AutoAdvance.countdownSeconds : nil)
            // В фоне карточку не видно, а отсчёт может не дождаться: следующая серия сразу.
            if countdown && (inBackground || pip.isActive) {
                playNext(automatic: true)
                return
            }
            // Под открытой шторкой не считаем: человек занят другим.
            if sheet != nil { stopCountdown() }
            countdownEnd = now + Double(AutoAdvance.countdownSeconds)
        }
    }

    // MARK: такт 4 раза в секунду

    private func tick() {
        let time = now
        if scrub == nil && barScrub == nil && series == nil { settleLastAction() }
        mutatePanel { _ = $0.tick(now: time) }
        mutateBanners { $0.update(now: time) }
        if deletedBookmark != nil && time >= deletedBookmarkEnd { deletedBookmark = nil }
        if seekBadge != nil && series == nil && time >= badgeEnd { seekBadge = nil }
        if flashText != nil && time >= flashEnd { flashText = nil }
        if unlockVisible && time >= unlockEnd { unlockVisible = false }
        tickSleep()
        if var card = nextCard, card.secondsLeft != nil {
            let left = Int((countdownEnd - time).rounded(.up))
            if left <= 0 {
                playNext(automatic: true)
            } else if left != card.secondsLeft {
                card.secondsLeft = left
                nextCard = card
            }
        }
    }

    // MARK: помощники

    func mutatePanel(_ change: (inout PanelVisibility) -> Void) {
        var copy = panel
        change(&copy)
        if copy != panel { panel = copy }
    }

    func mutateBanners(_ change: (inout BannerBoard) -> Void) {
        var copy = banners
        change(&copy)
        if copy != banners { banners = copy }
    }

    func post(_ kind: BannerKind, duration: Double?) {
        mutateBanners { $0.post(kind, duration: duration, now: now) }
    }

    func dismiss(_ kind: BannerKind) {
        mutateBanners { $0.remove(kind, now: now) }
    }

    /// Короткий ответ на действие по центру экрана.
    func flash(_ text: String, seconds: Double = 1.5) {
        flashText = text
        flashEnd = now + seconds
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    func hint(_ key: String, _ text: String) {
        var budget = app.hints
        guard budget.claim(key, alreadyShown: store.data.hintsShown) else { return }
        app.hints = budget
        store.markHint(key)
        store.save()
        hintText = text
        if sheet == nil {
            post(.hint, duration: 6)
        } else {
            hintWaiting = true
        }
    }

    func keepBadge() {
        // В UI-тестах значок держится дольше, чтобы тест успел его увидеть.
        badgeEnd = now + (UITestSupport.useSample ? 4 : 0.6)
    }

    func save(periodic: Bool = false) {
        guard duration > 0, !failed else { return }
        lastSave = now
        let time = engine.currentTime
        let total = duration
        let marks = bookmarks
        observeResume(time)
        let placeKnown = resumeGate.isOpen
        store.update(item.id) {
            $0.duration = total
            $0.bookmarks = marks
            guard placeKnown else { return }
            $0.position = time
            if ResumeRules.isWatched(position: time, duration: total) {
                $0.watched = true
            } else if time > ResumeRules.minimumPosition {
                $0.watched = false
            }
        }
        store.save(pushNow: !periodic)
    }

    private func observeResume(_ time: Double) {
        if !engine.isSeeking { resumeGate.observe(time) }
    }

    /// Пользователь сам выбрал место: сохранять можно, а откатывать после паузы нечего.
    func userChosePlace() {
        resumeGate.userMoved()
        rewind.reset()
    }

    /// Один раз за всё время. Ничего не останавливает и не ждёт.
    func showGuideIfDue() {
        guard !UITestSupport.useSample, !store.data.hintsShown.contains("guide"),
              !UIAccessibility.isVoiceOverRunning, !inBackground, !pip.isActive,
              !locked, sheet == nil, nextCard == nil else { return }
        // Это и есть подсказка этого запуска.
        var budget = app.hints
        _ = budget.claim("guide", alreadyShown: store.data.hintsShown)
        app.hints = budget
        store.markHint("guide")
        store.save()
        guideVisible = true
        mutatePanel { $0.hide() }
    }

    // MARK: действия

    /// Любое касание или кнопка: пользователь здесь и не спит.
    func userTouched() {
        // Само касание при этом работает как обычный жест.
        if guideVisible { guideVisible = false }
        autoAdvance.userTouched()
        extendSleepIfFading()
        lastAction.note(id: item.id, position: position)
        mutatePanel { $0.interaction(now: now) }
    }

    /// Действие выполнено (перемотка, ручная смена видео): для «Уснул?» важно место после него.
    func noteAction() {
        lastAction.note(id: item.id, position: duration > 0 ? engine.currentTime : 0)
    }

    func settleLastAction() {
        guard duration > 0, !isLoading else { return }
        lastAction.settle(id: item.id, position: engine.currentTime)
    }

    /// Карточка «Ещё одну?» остаётся, но сама ничего не включит.
    func stopCountdown() {
        if nextCard?.secondsLeft != nil { nextCard?.secondsLeft = nil }
    }

    func togglePlay() {
        userTouched()
        nextCard = nil
        pauseRequested = engine.isPlaying
        if engine.isPlaying { engine.pause() } else { engine.play() }
    }

    /// Перемотка по действию пользователя с возможностью вернуться.
    func userSeek(to time: Double, offerReturn: Bool = true) {
        let origin = engine.currentTime
        let target = clampTime(time, duration: duration)
        nextCard = nil
        userChosePlace()
        engine.seek(to: target, exact: true)
        position = target
        noteAction()
        if offerReturn { offerReturnPoint(from: origin, to: target) }
        updateNowPlaying()
    }

    func offerReturnPoint(from origin: Double, to target: Double) {
        guard ReturnPoint.shouldOffer(from: origin, to: target) else { return }
        returnTarget = origin
        dismiss(.returnPoint)
        post(.returnPoint, duration: ReturnPoint.visibleSeconds)
    }

    func returnBack() {
        userTouched()
        dismiss(.returnPoint)
        userSeek(to: returnTarget, offerReturn: false)
    }

    func playNext(automatic: Bool) {
        let id = nextCard?.itemID ?? queue.next
        nextCard = nil
        guard let id, let next = request.queue.first(where: { $0.id == id }) else { return }
        if automatic { autoAdvance.advancedAutomatically() } else { autoAdvance.userTouched() }
        open(next)
        if !automatic { noteAction() }
    }

    func playPrevious() {
        guard let id = queue.previous, let previous = request.queue.first(where: { $0.id == id }) else { return }
        autoAdvance.userTouched()
        open(previous)
        noteAction()
    }

    func lock() {
        userTouched()
        cancelGestures()
        endBarScrub()
        locked = true
        mutatePanel { $0.hide() }
        showUnlock()
        hint("lock", String(localized: "Чтобы разблокировать, удерживайте замок"))
    }

    func showUnlock() {
        unlockVisible = true
        unlockEnd = now + 3
    }

    func unlock() {
        locked = false
        unlockVisible = false
        Haptics.medium()
        mutatePanel { $0.show(now: now) }
    }

    private func sheetChanged(from old: PlayerSheet?) {
        if old == nil && sheet != nil {
            stopCountdown()
            cancelGestures()
            mutatePanel { $0.hold() }
        } else if old != nil && sheet == nil {
            mapFrames?.cancel()
            mutatePanel { $0.release(now: now) }
            if hintWaiting {
                hintWaiting = false
                post(.hint, duration: 6)
            }
        }
    }
}
