import AppKit
import Libmpv

/// Движок на libmpv. Свойства читаются не напрямую, а из кэша по наблюдениям:
/// синхронный вызов mpv с главного потока может зависнуть вместе с выводом картинки.
@MainActor
final class MPVEngine: PlayerEngine {
    var onEvent: ((EngineEvent) -> Void)?
    let view = VideoView(frame: NSRect(x: 0, y: 0, width: 960, height: 540))
    var videoView: NSView { view }

    private(set) var core: MPVCore?
    private let reader = DispatchQueue(label: "app.onemore.mpv-reader", qos: .userInitiated)

    private var time: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    private var size = CGSize.zero
    private var ready = false
    /// Номер загрузки: ответы о прежнем файле не считаются.
    private var loads = 0
    /// Дорожки, выбранные во время перемотки: ставятся после неё.
    private var laterTracks: [String: String] = [:]

    /// Одна перемотка в пути, следующая ждёт: при ведении по полосе кадры успевают показаться.
    private var seekTarget: Double?
    private var pendingSeek: (Double, Bool)?
    private static let seekID: UInt64 = 1

    var currentTime: Double { pendingSeek?.0 ?? seekTarget ?? time }
    var isSeeking: Bool { seekTarget != nil }

    var speed: Double = 1 { didSet { core?.set("speed", String(speed)) } }
    var volume: Double = 1 { didSet { core?.set("volume", String(min(max(volume, 0), 2) * 100)) } }

    static let options: [(String, String)] = [
        // Чужие настройки, скрипты и сеть плееру не нужны.
        ("config", "no"), ("load-scripts", "no"), ("ytdl", "no"), ("osc", "no"),
        ("input-default-bindings", "no"), ("input-vo-keyboard", "no"), ("input-media-keys", "no"),
        ("terminal", "no"), ("access-references", "no"),
        ("demuxer-lavf-o", "protocol_whitelist=[file,crypto,data]"),
        ("vo", "gpu-next"), ("gpu-api", "vulkan"), ("gpu-context", "moltenvk"),
        ("hwdec", "videotoolbox"), ("keep-open", "yes"), ("idle", "yes"),
        ("volume-max", "200"), ("audio-pitch-correction", "yes"),
        // mpv сам субтитры не включает: выбирает зритель или память папки (см. PlayerModel.loadTracks).
        ("sid", "no"),
        // Оформление одно на все текстовые дорожки: стили ASS из файла снимаются (как на iPhone, там текст рисует приложение).
        ("sub-ass-override", "strip"),
    ] + noScripts

    /// Встроенные скрипты mpv (LuaJIT) load-scripts=no не отключает: у каждого свой ключ.
    static let noScripts: [(String, String)] = [
        ("load-stats-overlay", "no"), ("load-console", "no"), ("load-auto-profiles", "no"), ("load-select", "no"),
        ("load-positioning", "no"), ("load-commands", "no"), ("load-context-menu", "no"),
    ]

    /// extra нужен пробному окну и замерам (например, mute).
    /// Без каталога кэша шейдеры собираются заново при каждом запуске.
    private static let cache: [(String, String)] = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("app.onemore.player.mac/shaders")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return [("gpu-shader-cache", "yes"), ("gpu-shader-cache-dir", dir.path)]
    }()

    init?(extra: [(String, String)] = [], log: String = "warn", onLog: ((String) -> Void)? = nil) {
        let observed: [(String, mpv_format)] = [
            ("time-pos", MPV_FORMAT_DOUBLE), ("duration", MPV_FORMAT_DOUBLE), ("pause", MPV_FORMAT_FLAG),
            ("eof-reached", MPV_FORMAT_FLAG), ("dwidth", MPV_FORMAT_DOUBLE), ("dheight", MPV_FORMAT_DOUBLE),
        ]
        final class Box { weak var engine: MPVEngine? }
        let box = Box()
        guard let core = MPVCore(options: Self.options + Self.cache + extra, wid: view.videoLayer, log: log, observe: observed, handler: { event in
            if case .log(let line) = event { onLog?(line); return }
            DispatchQueue.main.async { box.engine?.handle(event) }
        }) else { return nil }
        self.core = core
        box.engine = self
        view.onResize = { [weak self] in self?.scheduleRelayout() }
    }

    private var relayout = false
    private var nudged = false

    private func scheduleRelayout() {
        guard !relayout else { return }
        relayout = true
        // Не чаще 30 раз в секунду: каждый раз пересоздаётся цепочка кадров.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30) { [weak self] in
            guard let self else { return }
            relayout = false
            guard ready, size.height > 0 else { return }
            // Сборка MoltenVK в MPVKit не сообщает mpv о новом размере окна: картинка остаётся в старых
            // границах. Едва заметная смена пропорций заставляет mpv перенастроить вывод.
            nudged.toggle()
            core?.set("video-aspect-override", nudged ? String(format: "%.6f", size.width / size.height * 1.001) : "-1")
        }
    }

    deinit { core?.quit() }

    private func handle(_ event: MPVCore.Event) {
        switch event {
        case .property(let name, let value):
            switch name {
            case "time-pos": if let v = value as? Double { time = v; onEvent?(.time) }
            case "duration": duration = value as? Double ?? 0
            case "pause": isPlaying = !(value as? Bool ?? true); onEvent?(.playingChanged)
            case "eof-reached": if value as? Bool == true { onEvent?(.ended) }
            case "dwidth": if let v = value as? Double { size.width = v; if ready { onEvent?(.sizeChanged(size)) } }
            case "dheight": if let v = value as? Double { size.height = v; if ready { onEvent?(.sizeChanged(size)) } }
            default: break
            }
        case .restart:
            seekTarget = nil
            if let (target, exact) = pendingSeek {
                pendingSeek = nil
                seek(to: target, exact: exact)
            }
            if seekTarget == nil {
                applyLaterTracks()
            }
            if !ready { checkPlayable() }
            onEvent?(.time)
        case .commandFailed(let id, let message):
            if id == Self.seekID { seekTarget = nil; pendingSeek = nil; applyLaterTracks() }
            NSLog("mpv: команда не выполнена: %@", message)
        case .endFile(let error):
            if let error { onEvent?(.failed(error)) }
        case .fileLoaded:
            // Показ мог и не начаться: ни кадра, ни конца файла.
            checkPlayable(after: 5)
        case .log, .shutdown:
            break
        }
    }

    /// Готово, только если декодер выдал хоть кадр или звук: у файла из одних заголовков показ
    /// «начинается» и без них, и вместо карточки ошибки оставался чёрный экран.
    private func checkPlayable(after delay: Double = 0) {
        guard let core else { return }
        let load = loads
        reader.asyncAfter(deadline: .now() + delay) { [weak self] in
            var decoded = core.string("audio-params/format") != nil
            if !decoded {
                // Размер и даже кадр mpv называет и для обрывка из заголовка, но такой файл сразу
                // кончается, хотя обещает минуты. Конец отмечается чуть позже первого показа.
                usleep(300_000)
                let length = core.double("duration") ?? 0
                decoded = core.string("video-frame-info/interlaced") != nil
                    && (core.string("eof-reached") != "yes" || (length > 0 && length <= 1))
            }
            DispatchQueue.main.async {
                guard let self, self.loads == load, !self.ready else { return }
                // Второй ответ по той же загрузке не нужен.
                self.loads += 1
                guard decoded else { self.onEvent?(.failed("nothing to play")); return }
                self.ready = true
                self.onEvent?(.ready(duration: self.duration, size: self.size))
                self.warnIfSilent()
            }
        }
    }

    private func warnIfSilent() {
        guard let core else { return }
        reader.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            let hasTrack = (core.string("track-list") ?? "").contains("\"type\":\"audio\"")
            guard hasTrack, core.string("audio-params/format") == nil else { return }
            DispatchQueue.main.async { self?.onEvent?(.warning(L("error.audio"))) }
        }
    }

    func load(_ url: URL) {
        // Только локальные файлы: сетевые адреса сюда не должны доходить.
        guard url.isFileURL else { onEvent?(.failed(L("error.local"))); return }
        reset()
        core?.command(["loadfile", url.path, "replace"])
    }

    func unload() { reset(); core?.command(["stop"]) }

    private func reset() {
        ready = false; nudged = false; loads += 1; laterTracks = [:]
        // Выбор дорожек у mpv переходит на следующий файл: новое видео начинает с чистого.
        core?.set("sid", "no"); core?.set("aid", "auto")
        core?.set("video-zoom", "0"); core?.set("video-aspect-override", "-1"); seekTarget = nil; pendingSeek = nil; time = 0; duration = 0; size = .zero
    }

    func shutdown(completion: (() -> Void)? = nil) {
        onEvent = nil
        guard let core else { completion?(); return }
        self.core = nil
        core.quit(completion: completion)
    }

    func play() { core?.set("pause", "no") }
    func pause() { core?.set("pause", "yes") }

    func seek(to target: Double, exact: Bool) {
        let target = max(0, duration > 0 ? min(target, duration) : target)
        if seekTarget != nil { pendingSeek = (target, exact); return }
        seekTarget = target
        core?.command(["seek", String(target), exact ? "absolute+exact" : "absolute+keyframes"], id: Self.seekID)
    }

    /// Щипок: 1 = вся картинка, mpv считает масштаб степенью двойки.
    func setZoom(_ scale: Double) { core?.set("video-zoom", String(format: "%.4f", log2(scale))) }

    /// Сдвиг: плюс это субтитры позже.
    func setSubtitle(scale: Double, shift: Double) {
        core?.set("sub-scale", String(format: "%.2f", scale))
        core?.set("sub-delay", String(format: "%.2f", shift))
    }

    private var subtitlePosition = 100

    /// Доля высоты окна, на которую субтитры подняты от нижнего края.
    func setSubtitleLift(_ lift: Double) {
        let position = Int((100 - min(lift, 0.4) * 100).rounded())
        guard position != subtitlePosition else { return }
        subtitlePosition = position
        core?.set("sub-pos", String(position))
    }

    func step(frames: Int) {
        core?.command([frames < 0 ? "frame-back-step" : "frame-step"])
    }

    func tracks() async -> TrackList {
        guard let core else { return TrackList() }
        return await withCheckedContinuation { done in
            reader.async {
                var list = TrackList()
                for i in 0..<Int(core.double("track-list/count") ?? 0) {
                    let p = "track-list/\(i)/"
                    guard let type = core.string(p + "type"), let id = core.string(p + "id").flatMap(Int.init) else { continue }
                    let language = core.string(p + "lang")
                    let name = core.string(p + "title") ?? language ?? L("track.number", id)
                    let selected = core.string(p + "selected") == "yes"
                    var option = TrackOption(id: id, name: name, language: language)
                    option.file = core.string(p + "external-filename")
                    if type == "audio" { list.audio.append(option); if selected { list.selectedAudio = id } }
                    if type == "sub" { list.subtitles.append(option); if selected { list.selectedSubtitle = id } }
                }
                done.resume(returning: list)
            }
        }
    }

    func selectAudio(_ id: Int) { choose("aid", String(id)) }
    func selectSubtitle(_ id: Int?) {
        choose("sid", id.map(String.init) ?? "no")
        if id != nil { rereadPausedSubtitles() }
    }

    /// На паузе картинка новой дорожки (PGS) может так и не нарисоваться. Точная перемотка на то же место
    /// перечитывает субтитры. Не сразу: вместе со сменой дорожки она ушла бы на ключевой кадр.
    private func rereadPausedSubtitles() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let self, !self.isPlaying, self.seekTarget == nil, self.duration > 0 else { return }
            self.seek(to: self.currentTime, exact: true)
        }
    }
    /// Перемотка, отданная mpv сразу после смены дорожки, садится на следующий ключевой кадр:
    /// поэтому дорожка, выбранная во время перемотки, ждёт её конца.
    private func choose(_ name: String, _ value: String) {
        if seekTarget != nil { laterTracks[name] = value } else { laterTracks[name] = nil; core?.set(name, value) }
    }
    private func applyLaterTracks() {
        for (name, value) in laterTracks { core?.set(name, value) }
        laterTracks = [:]
    }
    /// В очереди чтения и с ожиданием: следующий tracks() уже видит новую дорожку.
    func addSubtitle(_ url: URL, select: Bool) {
        guard let core else { return }
        reader.async { core.commandSync(["sub-add", url.path, select ? "select" : "auto"]) }
    }
}
