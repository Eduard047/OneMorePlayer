import AppKit
import PlayerCore

struct NextCard: Equatable {
    var url: URL
    var secondsLeft: Int?
}

/// Всё поведение плеера: очередь, память места, панель, клавиши. Вид только показывает.
@MainActor
final class PlayerModel: ObservableObject {
    let engine: MPVEngine
    let store: WatchStore

    @Published private(set) var url: URL?
    @Published private(set) var position = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var isPlaying = false
    @Published private(set) var panel = PanelVisibility()
    @Published private(set) var seekBadge: Double?
    @Published private(set) var flashText: String?
    @Published private(set) var errorText: String?
    @Published private(set) var volume = 1.0
    @Published private(set) var muted = false
    @Published private(set) var tracks = TrackList()
    @Published private(set) var queue: [URL] = []
    @Published var nextCard: NextCard?
    @Published var helpShown = false
    @Published var soundShown = false { didSet { if soundShown != oldValue { soundShown ? holdPanel() : releasePanel() } } }
    @Published private(set) var tutorial: Tutorial?
    @Published var hover: Double?
    @Published private(set) var subtitleShift = 0.0
    @Published private(set) var subtitleScale = 1.0
    var onOpenSubtitles: (() -> Void)?
    /// Самопроверка показывает обучение только по просьбе и не трогает настоящие настройки.
    var showsTutorial = true
    var notesRecent = true
    let defaults: UserDefaults
    private(set) var cues: [SubtitleCue] = []

    private(set) var videoSize = CGSize.zero
    var onVideoSize: ((CGSize) -> Void)?
    var onPanel: ((Bool) -> Void)?
    var onToggleFullScreen: (() -> Void)?
    var onExitFullScreen: (() -> Bool)?
    var onToggleOnTop: (() -> Void)?
    var onOpen: (() -> Void)?
    var onAdd: (() -> Void)?
    /// Песочница: диалог, стоящий на папке видео. nil в ответе: отменён.
    var onAllowFolder: ((URL, @escaping (URL?) -> Void) -> Void)?
    var onScreen: ((Bool) -> Void)?
    var onChange: (() -> Void)?

    let library: LibraryModel
    @Published var overlay: PlayerOverlay? {
        didSet { if (overlay == nil) != (oldValue == nil) { overlay == nil ? releasePanel() : holdPanel() } }
    }
    /// Выбранная строка или клетка открытой панели.
    @Published var overlayIndex = 0
    @Published var query = "" { didSet { if query != oldValue { overlayIndex = 0 } } }
    @Published var mapCount = 24
    @Published var mapImages: [Int: CGImage] = [:]
    var mapFlag: Offline.Flag?
    @Published var bookmarks: [Double] = []
    @Published var pointA: Double?
    @Published var pointB: Double?
    @Published var savedFile: URL?
    @Published var cutting = false
    @Published var locked = false
    var unlockWork: DispatchWorkItem?
    var savedEnd = 0.0
    /// Самопроверка пишет во временную папку, а не в ~/Movies и ~/Pictures.
    var moviesFolder = Sandbox.folder(.moviesDirectory).appendingPathComponent("One More")
    var picturesFolder = Sandbox.folder(.picturesDirectory).appendingPathComponent("One More")

    // Умные функции (PlayerModel+Smart).
    @Published var nightSound = false
    @Published var skipSilence = false
    @Published var analysis: AudioAnalysis?
    @Published var banners = BannerBoard()
    @Published var sleep = SleepTimer()
    @Published var fade = 1.0
    @Published var intro: IntroMarker?
    @Published var recapImages: [Int: CGImage] = [:]
    @Published var recapTimes: [Double] = []
    @Published var compact = false
    @Published var seekStep = 5 { didSet { defaults.set(seekStep, forKey: "seekStep"); KeyMap.seekStep = seekStep; onSettings?() } }
    /// Что после конца видео: дальше, ещё раз или остановиться.
    @Published var endAction = EndAction.next { didSet { defaults.set(endAction.rawValue, forKey: "endAction"); if endAction != .next { nextCard = nil } } }
    /// «Уснул?»: затихать под конец таймера и помнить место.
    @Published var sleepDetect = true { didSet { defaults.set(sleepDetect, forKey: "sleepDetect"); if !sleepDetect && fade != 1 { fade = 1; updateGain() } } }
    @Published var remind = true { didSet { defaults.set(remind, forKey: "recap") } }
    @Published var autoSkipIntro = false { didSet { defaults.set(autoSkipIntro, forKey: "autoSkipIntro") } }
    @Published var subtitleBox = false { didSet { defaults.set(subtitleBox, forKey: "subtitleBox"); applySubtitleLook() } }
    let gain = GainDriver()
    var gainCurve: GainCurve?
    var silentSpans: [TimeSpan] = []
    var skippedSeconds = 0.0
    var analysisCancel: Offline.Flag?
    var analysisFolder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("app.onemore.player.mac/analysis")
    var lastAction = LastAction()
    var sleptTarget: Double?
    var returnTarget: Double?
    var recapPosition: Double?
    var introStart: Double?
    private var outputWatch: OutputWatch?
    var rewind = PauseRewind()
    /// Часы паузы идут и пока компьютер спит.
    var wallClock: () -> Double = { Date().timeIntervalSince1970 }
    /// Плашка с одним действием: «Вернуть» закладку, «Конец заставки здесь».
    @Published var actionNotice: ActionNotice?
    var introSkipper = IntroSkipper()
    private var dragOrigin: Double?
    private var mouse = NSPoint.zero
    /// Обмен местом просмотра между устройствами через iCloud.
    @Published var cloudSync = true { didSet { defaults.set(cloudSync, forKey: "cloudSync") } }
    /// nil: в этой сборке нет iCloud, и переключатель скрыт.
    @Published private(set) var cloud: CloudPositions?
    /// Видео оставлено: позднее сохранение затёрло бы взятое из iCloud.
    private var released = false
    var onToggleCompact: (() -> Void)?
    var onSettings: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var replayIdle: Bool { replay == nil }

    private var series = SeekAccumulator()
    private var autoAdvance = AutoAdvance()
    private var resumeGate = ResumeGate()
    private var replay: ReplayPlan?
    private var replayEnabledSubtitle = false
    private(set) var timeline: SubtitleTimeline?
    private var queueInfo = PlayQueue.around("", in: [])
    @Published private(set) var baseSpeed = 1.0
    private var badgeEnd = 0.0, flashEnd = 0.0, countdownEnd = 0.0, lastSave = 0.0
    private var zoom = 1.0
    private(set) var generation = 0
    private(set) var ready = false
    private var ticker: Timer?
    private var activity: NSObjectProtocol?

    var now: Double { ProcessInfo.processInfo.systemUptime }
    var title: String { url?.lastPathComponent ?? "" }
    var hasPrevious: Bool { queueInfo.previous != nil }
    var hasNext: Bool { queueInfo.next != nil }

    init(engine: MPVEngine, store: WatchStore, defaults: UserDefaults = .standard, thumbnails: URL? = nil) {
        library = LibraryModel(defaults: defaults, store: store, cache: thumbnails)
        self.defaults = defaults
        self.engine = engine
        self.store = store
        let saved = defaults.object(forKey: "volume") as? Double
        volume = saved ?? 1
        engine.volume = volume
        subtitleScale = defaults.object(forKey: "subtitleScale") as? Double ?? 1
        engine.setSubtitle(scale: subtitleScale, shift: 0)
        nightSound = defaults.bool(forKey: "nightSound")
        skipSilence = defaults.bool(forKey: "skipSilence")
        seekStep = defaults.object(forKey: "seekStep") as? Int ?? 5
        KeyMap.seekStep = seekStep
        endAction = Self.storedEndAction(defaults)
        sleepDetect = defaults.object(forKey: "sleepDetect") as? Bool ?? true
        remind = defaults.object(forKey: "recap") as? Bool ?? true
        autoSkipIntro = defaults.bool(forKey: "autoSkipIntro")
        subtitleBox = defaults.bool(forKey: "subtitleBox")
        cloudSync = defaults.object(forKey: "cloudSync") as? Bool ?? true
        applySubtitleLook()
        engine.onEvent = { [weak self] event in self?.handle(event) }
        outputWatch = OutputWatch { [weak self] in self?.outputLost() }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        showPanel()
    }

    /// Раньше был один переключатель «включать следующее видео».
    static func storedEndAction(_ defaults: UserDefaults) -> EndAction {
        if let saved = defaults.string(forKey: "endAction").flatMap(EndAction.init) { return saved }
        return defaults.object(forKey: "autoNext") as? Bool == false ? .stop : .next
    }

    func cycleEndAction() {
        let all = EndAction.allCases
        endAction = all[((all.firstIndex(of: endAction) ?? 0) + 1) % all.count]
    }

    /// Наушники выдернули: фраза оборвана, потом вернуться на несколько секунд.
    func outputLost() {
        if ready { rewind.paused(position: engine.currentTime, now: wallClock(), byOutside: true) }
        pause()
    }

    // MARK: iCloud

    /// Приложение даёт настоящее хранилище только подписанной с правом сборке, самопроверка своё в памяти.
    func attachCloud(_ values: CloudKeyValues) {
        cloud = CloudPositions(store: store, cloud: values, enabled: $cloudSync.eraseToAnyPublisher()) { [weak self] in
            self?.store.save()
            self?.library.identifyAgain()
        }
    }

    // MARK: открытие

    func open(_ file: URL) {
        let file = file.standardizedFileURL
        // Система может прислать тот же файл второй раз (аргумент запуска и «Открыть»).
        if file == url, errorText == nil { return }
        leave()
        generation += 1
        let fromLibrary = url == nil
        url = file
        if fromLibrary { onScreen?(false) }
        library.opened(file)
        resetFeatures()
        queue = VideoFiles.siblings(of: file)
        queueInfo = PlayQueue.around(file.path, in: queue.map { QueueItem(id: $0.path, name: $0.lastPathComponent) })
        ready = false
        errorText = nil
        nextCard = nil
        seekBadge = nil
        replay = nil
        replayEnabledSubtitle = false
        timeline = nil
        cues = []
        hover = nil
        soundShown = false
        tracks = TrackList()
        series.reset()
        position = 0
        duration = 0
        zoom = 1
        resumeGate = ResumeGate()
        // Прежнее видео не должно звучать, пока грузится новое.
        engine.pause()
        if notesRecent { NSDocumentController.shared.noteNewRecentDocumentURL(file) }
        let current = generation
        Task {
            let content = await Task.detached { ContentKey.read(file) }.value
            guard current == generation else { return }
            // До загрузки: место берётся из записи этого содержимого.
            if store.identify(file.path, content: content) { store.save() }
            engine.load(file)
        }
    }

    func playPrevious() { if let id = queueInfo.previous { open(URL(fileURLWithPath: id)) } }
    func playNext(automatic: Bool = false) {
        guard let id = queueInfo.next else { return }
        if automatic { autoAdvance.advancedAutomatically() } else { autoAdvance.userTouched() }
        open(URL(fileURLWithPath: id))
    }

    // MARK: события движка

    private func handle(_ event: EngineEvent) {
        switch event {
        case .ready(let d, let size): loaded(duration: d, size: size)
        case .sizeChanged(let size):
            if size != videoSize, size.width > 0, size.height > 0 { videoSize = size; onVideoSize?(size) }
        case .time: timeChanged()
        case .playingChanged: playingChanged()
        case .ended: ended()
        case .warning(let text): flash(text, seconds: 4)
        case .failed(let text):
            errorText = url.map { "\($0.lastPathComponent)\n" } ?? ""
            errorText! += L("error.open")
            NSLog("mpv: %@", text)
            ready = false
            showPanel()
            onChange?()
        }
    }

    var memoryKey: String? { url?.deletingLastPathComponent().path }

    private func loaded(duration d: Double, size: CGSize) {
        guard let url else { return }
        ready = true
        released = false
        // До чтения записи: новости, пришедшие во время загрузки, уже в ней, а после этого место не прыгает.
        store.hold(url.path)
        duration = d
        if size.width > 0, size.height > 0 { videoSize = size; onVideoSize?(size) }
        let memory = memoryKey.map { store.folderMemory($0) } ?? FolderMemory()
        baseSpeed = memory.speed.map(SpeedRules.snap) ?? 1
        engine.speed = baseSpeed
        engine.volume = volume
        subtitleShift = memory.subtitleShift ?? 0
        engine.setSubtitle(scale: subtitleScale, shift: subtitleShift)
        let saved = store.state(url.path).position
        if let resume = ResumeRules.resumePosition(saved: saved, duration: d) {
            resumeGate = ResumeGate(target: resume)
            engine.seek(to: resume, exact: true)
            position = resume
            flash(L("flash.resumed", TimeFormat.clock(resume)), seconds: 3)
        }
        bookmarks = store.state(url.path).bookmarks
        let previous = store.state(url.path)
        intro = memoryKey.flatMap { store.intro(folder: $0) }
        if sleepDetect, let slept = previous.sleptAfter, slept < d {
            sleptTarget = slept
            post(.sleptAfter, duration: 15)
            store.update(url.path) { $0.sleptAfter = nil }
        }
        if remind, let resume = ResumeRules.resumePosition(saved: saved, duration: d),
           Recap.shouldOffer(lastOpened: previous.lastOpened, now: Date(), resumePosition: resume) {
            recapPosition = resume
            post(.recap, duration: 15)
        }
        store.update(url.path) { $0.lastOpened = Date(); $0.duration = d }
        store.save()
        rewind.reset()
        engine.play()
        showPanel()
        loadTracks(memory)
        offerFolderAccess()
        if showsTutorial && !defaults.bool(forKey: "tutorialDone") && tutorial == nil { startTutorial() }
        onChange?()
    }

    /// late: видео уже идёт, а доступ к папке только что получен; выбранное человеком не меняется.
    private func loadTracks(_ memory: FolderMemory, late: Bool = false) {
        guard let url else { return }
        let current = generation
        let chosen = library.access.subtitle(for: url)
        Task {
            var list = await engine.tracks()
            guard current == generation else { return }
            // Файл субтитров рядом (в том числе в папке Subs): для показа и для «Что он сказал?».
            let found = await Task.detached { () -> (URL, [SubtitleCue])? in
                guard let file = chosen ?? SubtitleMatch.find(for: url, language: systemLanguage),
                      let data = try? Data(contentsOf: file) else { return nil }
                return (file, SubtitleParser.parse(data))
            }.value
            guard current == generation else { return }
            if let (file, found) = found {
                cues = found
                timeline = SubtitleTimeline(cues: found, offset: subtitleShift)
                // Рядом с видео mpv находит файл сам; из папки Subs добавляется здесь.
                // Выбранного руками mpv сам не подхватит, даже если рядом есть другой.
                if !list.subtitles.contains(where: { chosen == nil ? $0.file != nil : $0.file == file.path }) {
                    engine.addSubtitle(file, select: false)
                    list = await engine.tracks()
                }
            }
            guard current == generation else { return }
            if memory.audioLanguage != nil || memory.audioName != nil,
               let id = TrackMatch.best(list.audio.map(Self.candidate), language: memory.audioLanguage, name: memory.audioName) {
                engine.selectAudio(id); list.selectedAudio = id
            }
            // Встроенные только по выбору (этому или запомненному для папки); файл рядом виден сразу, пока не выключили.
            if memory.subtitlesOn != false && !(late && list.selectedSubtitle != nil) {
                let remembered = memory.wantsEmbeddedSubtitles
                    ? TrackMatch.best(list.subtitles.map(Self.candidate), language: memory.subtitleLanguage, name: memory.subtitleName) : nil
                let beside = list.subtitles.first { $0.file != nil && $0.file == found?.0.path } ?? list.subtitles.first { $0.file != nil }
                if let id = remembered ?? beside?.id { engine.selectSubtitle(id); list.selectedSubtitle = id }
            }
            tracks = list
            onChange?()
            needAnalysis()
        }
    }

    // MARK: доступ к папке (песочница)

    /// Открыт один файл: субтитры и следующую серию видно только после разрешения на папку.
    private func offerFolderAccess() {
        guard let url, library.access.shouldOffer(for: url) else { return }
        let folder = url.deletingLastPathComponent()
        // Не offer(): строка «продолжаем с места» должна остаться, плашка встанет после неё.
        actionNotice = ActionNotice(text: L("notice.folder"), button: L("notice.allow"), end: nil,
                                    close: { [weak self] in self?.library.access.decline(folder.path) }) { [weak self] in
            self?.actionNotice = nil
            self?.onAllowFolder?(folder) { picked in
                if let picked { self?.folderAllowed(picked) } else { self?.library.access.decline(folder.path) }
            }
        }
    }

    /// Очередь и субтитры рядом подхватываются, видео не переоткрывается.
    func folderAllowed(_ folder: URL) {
        library.access.allow(folder)
        guard let url else { return }
        queue = VideoFiles.siblings(of: url)
        queueInfo = PlayQueue.around(url.path, in: queue.map { QueueItem(id: $0.path, name: $0.lastPathComponent) })
        if ready { loadTracks(memoryKey.map { store.folderMemory($0) } ?? FolderMemory(), late: true) }
        onChange?()
    }

    private static func candidate(_ t: TrackOption) -> TrackMatch.Candidate {
        TrackMatch.Candidate(id: t.id, language: t.language, name: t.name)
    }

    /// Для языка системы: в файле бывает «rus», у системы «ru».
    private static func twoLetter(_ t: TrackOption) -> TrackMatch.Candidate {
        let code = t.language.map { Locale.LanguageCode($0).identifier(.alpha2) ?? $0 }
        return TrackMatch.Candidate(id: t.id, language: code, name: t.name)
    }

    private func playingChanged() {
        let playing = engine.isPlaying
        guard playing != isPlaying else { return }
        isPlaying = playing
        if !playing {
            rewind.paused(position: engine.currentTime, now: wallClock(), byOutside: false)
            save()
        } else if let target = rewind.resumed(position: engine.currentTime, now: wallClock()) {
            engine.seek(to: target, exact: true)
            gain.jump(to: target)
            position = target
        }
        mutatePanel { $0.setPlaying(playing, now: now) }
        // Экран не гаснет, пока идёт видео.
        if playing {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "playback")
        } else if let a = activity {
            ProcessInfo.processInfo.endActivity(a); activity = nil
        }
        onChange?()
    }

    private func timeChanged() {
        guard ready, duration > 0 else { return }
        let time = engine.currentTime
        if time != position { position = time }
        resumeGate.observe(time)
        if let plan = replay, Replay.isFinished(plan, position: time) || Replay.wasLeft(plan, position: time) { endReplay() }
        updateIntro(time)
        skipSilenceIfNeeded(time)
        if isPlaying && now - lastSave >= ResumeRules.saveEvery { save(periodic: true) }
    }

    private func ended() {
        guard ready else { return }
        resumeGate.userMoved()
        endReplay()
        position = duration
        save()
        showPanel()
        if sleep.mode == .endOfVideo { expireSleep(); return }
        if endAction == .repeatOne {
            rewind.reset()
            position = 0
            engine.seek(to: 0, exact: true)
            gain.jump(to: 0)
            engine.play()
            return
        }
        guard endAction == .next, let id = queueInfo.next else { return }
        let countdown = queueInfo.isSeries && autoAdvance.allowsCountdown
        nextCard = NextCard(url: URL(fileURLWithPath: id), secondsLeft: countdown ? AutoAdvance.countdownSeconds : nil)
        countdownEnd = now + Double(AutoAdvance.countdownSeconds)
    }

    private func tick() {
        let time = now
        mutatePanel { _ = $0.tick(now: time) }
        // Замок, обучение и размер окна меняются без смены панели.
        liftSubtitles()
        var board = banners
        board.update(now: time)
        if board != banners { banners = board }
        lastAction.settle(id: url?.path ?? "", position: position)
        tickSleep()
        if seekBadge != nil && time >= badgeEnd { seekBadge = nil }
        if flashText != nil && time >= flashEnd { flashText = nil }
        if let end = actionNotice?.end, time >= end { actionNotice = nil }
        if savedFile != nil && time >= savedEnd { savedFile = nil }
        if var card = nextCard, let shown = card.secondsLeft {
            let left = Int((countdownEnd - time).rounded(.up))
            if left <= 0 { playNext(automatic: true) }
            else if left != shown { card.secondsLeft = left; nextCard = card }
        }
    }

    func save(periodic: Bool = false) {
        guard ready, !released, let url, duration > 0, resumeGate.isOpen else { return }
        lastSave = now
        let time = position
        store.update(url.path) {
            $0.position = ResumeRules.isWatched(position: time, duration: duration) ? 0 : time
            // Смотрят заново: отметка снимается, как на iPhone.
            if ResumeRules.isWatched(position: time, duration: duration) { $0.watched = true }
            else if time > ResumeRules.minimumPosition { $0.watched = false }
        }
        store.save(pushNow: !periodic)
    }

    /// Последнее сохранение открытого видео (закрытие, другое видео, выход): после него новости о нём снова принимаются.
    func leave() {
        save()
        released = true
        store.hold(nil)
        store.save()
    }

    // MARK: панель

    func mutatePanel(_ change: (inout PanelVisibility) -> Void) {
        var copy = panel
        change(&copy)
        // Ошибка и карточка без панели не читаются.
        if errorText != nil && !copy.isVisible { return }
        guard copy != panel else { return }
        let flipped = copy.isVisible != panel.isVisible
        panel = copy
        if flipped { onPanel?(copy.isVisible); liftSubtitles() }
    }

    /// Пока видна нижняя полоса, субтитры стоят над ней, а не под ней.
    func liftSubtitles() {
        let height = Double(engine.view.bounds.height)
        let covered = panel.isVisible && url != nil && !compact && !locked && tutorial == nil && errorText == nil && height > 0
        // 88 это высота нижней полосы; 0.03 это отступ, который у субтитров есть и так.
        engine.setSubtitleLift(covered ? max(0, 88 / height - 0.03) : 0)
    }

    func showPanel() { mutatePanel { $0.show(now: now) } }
    func togglePanel() { mutatePanel { $0.toggle(now: now) } }
    func holdPanel() { mutatePanel { $0.hold() } }
    func releasePanel() { mutatePanel { $0.release(now: now) } }

    /// Плашка с действием важнее прежней всплывающей строки: иначе та её закрывает.
    func offer(_ notice: ActionNotice) {
        flashText = nil
        actionNotice = notice
    }

    func flash(_ text: String, seconds: Double = 1.5) {
        flashText = text
        flashEnd = now + seconds
    }

    /// Человек что-то сделал сам: серии не переключаются без спроса.
    func userTouched() {
        autoAdvance.userTouched()
        noteActivity()
        mutatePanel { $0.interaction(now: now) }
    }

    // MARK: перемотка

    func seek(to time: Double, exact: Bool, jump: Bool = true) {
        guard ready, duration > 0 else { return }
        userTouched()
        nextCard = nil
        rewind.reset()
        resumeGate.userMoved()
        let target = releaseTarget(clampTime(time, duration: duration), duration: duration, playing: isPlaying)
        if jump && dragOrigin == nil { noteJump(from: position, to: target) }
        engine.seek(to: target, exact: exact)
        gain.jump(to: target)
        position = target
        onChange?()
    }

    /// Клавиши и двойные щелчки: серия складывается, mpv получает только последнюю цель.
    func seek(by delta: Double) {
        guard ready, duration > 0 else { return }
        let target = series.add(delta, position: engine.currentTime, duration: duration, now: now)
        seekBadge = series.total
        badgeEnd = now + SeekAccumulator.window
        seek(to: target, exact: true)
    }

    /// Ведение по полосе: пока ведут, кадры приблизительные, на отпускании точный.
    func scrub(to fraction: Double, finished: Bool) {
        series.reset()
        let target = min(max(fraction, 0), 1) * duration
        if !finished && dragOrigin == nil { dragOrigin = position }
        let origin = dragOrigin
        seek(to: target, exact: finished, jump: origin == nil)
        if finished {
            dragOrigin = nil
            if let origin { noteJump(from: origin, to: target) }
        }
    }

    func togglePlay() {
        guard ready else { return }
        userTouched()
        if nextCard != nil { playNext(); return }
        if isPlaying { engine.pause(); showPanel() }
        else {
            if duration > 0 && position >= duration - 0.3 { seek(to: 0, exact: true) }
            engine.play()
        }
    }

    func pause() { engine.pause() }
    func play() { if ready { engine.play() } }

    // MARK: звук, скорость, дорожки

    func setVolume(_ value: Double) {
        userTouched()
        volume = (min(max(value, 0), 2) * 100).rounded() / 100
        engine.volume = volume
        updateGain()
        defaults.set(volume, forKey: "volume")
        if muted { toggleMute() }
        flash(L("flash.volume", Int((volume * 100).rounded())))
    }

    func toggleMute() {
        userTouched()
        muted.toggle()
        engine.core?.set("mute", muted ? "yes" : "no")
        if muted { flash(L("flash.muted")) }
    }

    /// Движение мыши: только настоящее, а не перерисовка под стоящим курсором.
    func mouseMoved() {
        let now = NSEvent.mouseLocation
        if now != mouse { mouse = now; userActivity() }
        showPanel()
    }

    private func changeSpeed(_ value: Double) {
        userTouched()
        endReplay()
        baseSpeed = SpeedRules.snap(value)
        engine.speed = baseSpeed
        remember { $0.speed = baseSpeed }
        flash(L("flash.speed", TimeFormat.speed(baseSpeed, locale: appLocale)))
        onChange?()
    }

    private static let speeds = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3, 4]

    func remember(_ change: (inout FolderMemory) -> Void) {
        guard let key = memoryKey else { return }
        var memory = store.folderMemory(key)
        change(&memory)
        store.setFolderMemory(memory, folder: key)
        store.save()
    }

    func selectAudio(_ id: Int) {
        guard let track = tracks.audio.first(where: { $0.id == id }) else { return }
        userTouched()
        engine.selectAudio(id)
        tracks.selectedAudio = id
        cancelAnalysis()
        needAnalysis()
        remember { $0.audioLanguage = track.language; $0.audioName = track.name }
        flash(L("flash.audio", track.name))
    }

    func selectSubtitle(_ id: Int?) {
        userTouched()
        replayEnabledSubtitle = false
        engine.selectSubtitle(id)
        tracks.selectedSubtitle = id
        let track = tracks.subtitles.first { $0.id == id }
        remember {
            $0.subtitlesOn = id != nil
            if let track { $0.subtitleLanguage = track.language; $0.subtitleName = track.name }
        }
        if let track { flash(L("flash.subtitles", track.name)) } else { flash(L("flash.subtitlesOff")) }
    }

    private func toggleSubtitles() {
        if tracks.selectedSubtitle != nil { selectSubtitle(nil); return }
        let memory = memoryKey.map { store.folderMemory($0) } ?? FolderMemory()
        let best = TrackMatch.best(tracks.subtitles.map(Self.candidate), language: memory.subtitleLanguage, name: memory.subtitleName)
        if let id = best ?? tracks.subtitles.first?.id { selectSubtitle(id) } else { flash(L("flash.noSubtitles")) }
    }

    private func nextAudio() {
        guard !tracks.audio.isEmpty else { return }
        let at = tracks.audio.firstIndex { $0.id == tracks.selectedAudio } ?? -1
        selectAudio(tracks.audio[(at + 1) % tracks.audio.count].id)
    }

    // MARK: субтитры из файла, сдвиг, размер

    func addSubtitles(_ file: URL) {
        guard ready else { return }
        userTouched()
        let current = generation
        engine.addSubtitle(file, select: true)
        if let url { library.access.remember(subtitle: file, for: url) }
        remember { $0.subtitlesOn = true; $0.subtitleLanguage = nil; $0.subtitleName = nil }
        Task {
            let parsed = await Task.detached { (try? Data(contentsOf: file)).map { SubtitleParser.parse($0) } ?? [] }.value
            let list = await engine.tracks()
            guard current == generation else { return }
            cues = parsed
            timeline = parsed.isEmpty ? nil : SubtitleTimeline(cues: parsed, offset: subtitleShift)
            replayEnabledSubtitle = false
            tracks = list
        }
    }

    func shiftSubtitles(_ delta: Double) {
        subtitleShift = (min(max(subtitleShift + delta, -30), 30) * 10).rounded() / 10
        engine.setSubtitle(scale: subtitleScale, shift: subtitleShift)
        if !cues.isEmpty { timeline = SubtitleTimeline(cues: cues, offset: subtitleShift) }
        remember { $0.subtitleShift = subtitleShift }
    }

    func scaleSubtitles(_ delta: Double) {
        subtitleScale = (min(max(subtitleScale + delta, 0.5), 2) * 10).rounded() / 10
        engine.setSubtitle(scale: subtitleScale, shift: subtitleShift)
        defaults.set(subtitleScale, forKey: "subtitleScale")
    }

    // MARK: обучение и открытие перетаскиванием

    func startTutorial() {
        closeOverlay()
        helpShown = false
        soundShown = false
        if tutorial == nil { holdPanel() }
        tutorial = Tutorial()
        showPanel()
    }

    func endTutorial() {
        guard tutorial != nil else { return }
        tutorial = nil
        defaults.set(true, forKey: "tutorialDone")
        releasePanel()
    }

    /// Нажатие клавиши (не мышь и не меню): только оно двигает обучение.
    func keyPressed(_ action: PlayerAction, isRepeat: Bool) {
        if action == .exitFullScreen && tutorial != nil && !helpShown {
            // На последней карточке Esc заодно выходит из полного экрана: об этом там и написано.
            let done = tutorial?.isDone == true
            endTutorial()
            if done { _ = onExitFullScreen?() }
            return
        }
        userActivity()
        if !isRepeat { tutorial?.pressed(action) }
        perform(action)
    }

    func drop(_ providers: [NSItemProvider]) -> Bool {
        let usable = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !usable.isEmpty, !locked else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        nonisolated(unsafe) var urls: [URL] = []
        for provider in usable {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { lock.lock(); urls.append(url); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.receive(urls) }
        }
        return true
    }

    /// Одно видео играет сразу; папки и несколько файлов добавляются в библиотеку.
    func receive(_ urls: [URL]) {
        if urls.count == 1, let file = urls.first, !file.hasDirectoryPath, VideoFiles.isVideo(file) || self.url != nil {
            open(file)
        } else if !urls.isEmpty {
            library.add(urls)
            closeVideo()
        }
    }

    /// Назад в библиотеку: место запоминается, видео выгружается.
    func closeVideo() {
        guard url != nil else { return }
        leave()
        endTutorial()
        generation += 1
        resetFeatures()
        engine.pause()
        engine.unload()
        ready = false
        url = nil
        queue = []
        queueInfo = PlayQueue.around("", in: [])
        errorText = nil
        nextCard = nil
        seekBadge = nil
        flashText = nil
        replay = nil
        timeline = nil
        cues = []
        soundShown = false
        helpShown = false
        tracks = TrackList()
        position = 0
        duration = 0
        isPlaying = false
        // Иначе панель считает, что видео идёт, и прячет кнопки окна.
        mutatePanel { $0.setPlaying(false, now: now) }
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        showPanel()
        library.shown()
        onScreen?(true)
        onChange?()
    }

    // MARK: «Что он сказал?»

    func sayAgain() {
        guard ready, duration > 0 else { return }
        userTouched()
        nextCard = nil
        let plan = Replay.plan(position: engine.currentTime, timeline: timeline, previous: replay)
        let wasIdle = replay == nil
        replay = plan
        series.reset()
        rewind.reset()
        resumeGate.userMoved()
        engine.speed = Replay.speed
        engine.seek(to: plan.start, exact: true)
        // Субтитры на время повтора включаются сами, на языке системы.
        if wasIdle, tracks.selectedSubtitle == nil,
           let id = TrackMatch.best(tracks.subtitles.map(Self.twoLetter), language: systemLanguage, name: nil) ?? tracks.subtitles.first?.id {
            engine.selectSubtitle(id)
            replayEnabledSubtitle = true
        }
        position = plan.start
        engine.play()
        flash(L("flash.replay"))
    }

    private func endReplay() {
        guard replay != nil else { return }
        replay = nil
        engine.speed = baseSpeed
        if replayEnabledSubtitle { engine.selectSubtitle(nil); replayEnabledSubtitle = false }
    }

    // MARK: щипок

    func magnify(by delta: Double) {
        zoom = min(max(zoom * (1 + delta), 1), 4)
        engine.setZoom(zoom)
    }

    // MARK: действия из KeyMap

    func perform(_ action: PlayerAction) {
        guard !locked else { return }
        if url == nil {
            switch action {
            case .open: onOpen?()
            case .help: helpShown.toggle()
            case .search: library.focusSearch += 1
            case .library: library.up()
            case .exitFullScreen:
                if helpShown { helpShown = false }
                else if onExitFullScreen?() != true { library.up() }
            case .fullScreen: onToggleFullScreen?()
            case .onTop: onToggleOnTop?()
            case .settings: onOpenSettings?()
            default: break
            }
            return
        }
        switch action {
        case .playPause, .playPauseK: togglePlay()
        case .back: seek(by: -Double(seekStep))
        case .forward: seek(by: Double(seekStep))
        case .backSmall: seek(by: -1)
        case .forwardSmall: seek(by: 1)
        case .backBig: seek(by: -30)
        case .forwardBig: seek(by: 30)
        case .previousVideo: autoAdvance.userTouched(); playPrevious()
        case .nextVideo: playNext()
        case .volumeUp: setVolume(volume + 0.05)
        case .volumeDown: setVolume(volume - 0.05)
        case .mute: toggleMute()
        case .fullScreen: onToggleFullScreen?()
        case .exitFullScreen:
            if helpShown { helpShown = false }
            else if overlay != nil { closeOverlay() }
            else if nextCard != nil { nextCard = nil }
            else if onExitFullScreen?() != true { closeVideo() }
        case .onTop: onToggleOnTop?()
        case .slower: changeSpeed(Self.speeds.last { $0 < baseSpeed - 0.001 } ?? 0.25)
        case .faster: changeSpeed(Self.speeds.first { $0 > baseSpeed + 0.001 } ?? 4)
        case .normalSpeed: changeSpeed(1)
        case .frameBack, .frameForward:
            // Только на паузе: на ходу кадр не разглядеть.
            guard ready, !isPlaying else { return }
            userTouched(); series.reset(); resumeGate.userMoved()
            engine.step(frames: action == .frameBack ? -1 : 1)
        case .jump0, .jump1, .jump2, .jump3, .jump4, .jump5, .jump6, .jump7, .jump8, .jump9:
            series.reset()
            seek(to: duration * Double(KeyMap.binding(action).digit!) / 10, exact: true)
            showPanel()
        case .subtitles: toggleSubtitles()
        case .audioTrack: nextAudio()
        case .replay: sayAgain()
        case .help: closeOverlay(); helpShown.toggle()
        case .open: onOpen?()
        case .library: closeVideo()
        case .map: overlay == .map ? closeOverlay() : openMap()
        case .markA: setPointA()
        case .markB: setPointB()
        case .cut: cut()
        case .bookmark: addBookmark()
        case .search: openSearch()
        case .screenshot: snapshotFrame()
        case .lock: lock()
        case .night: toggleNightSound()
        case .silence: toggleSkipSilence()
        case .pip: toggleCompact()
        case .sleep: overlay == .sleep ? closeOverlay() : openSleep()
        case .recap: overlay == .recap ? closeRecap() : showRecap()
        case .introStart: markIntroStart()
        case .introEnd: markIntroEnd()
        case .skipIntro: skipIntro()
        case .undoJump: undoJump()
        case .settings: onOpenSettings?()
        }
    }

    func shutdown(completion: @escaping () -> Void) {
        leave()
        analysisCancel?.set()
        gain.stop()
        ticker?.invalidate()
        engine.shutdown(completion: completion)
    }
}
