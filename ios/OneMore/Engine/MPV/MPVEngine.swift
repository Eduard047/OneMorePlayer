import AVFoundation
import Libmpv
import UIKit
import PlayerCore

/// MoltenVK иногда сбрасывает drawableSize в 1x1, из-за этого картинка мигает (mpv PR 13651).
final class MPVLayer: CAMetalLayer {
    /// Сколько кадров взято на отрисовку: по нему видно, что картинка обновляется.
    let drawn = Counter()

    override var drawableSize: CGSize {
        get { super.drawableSize }
        set { if newValue.width > 1, newValue.height > 1 { super.drawableSize = newValue } }
    }

    override func nextDrawable() -> CAMetalDrawable? {
        drawn.add(1)
        return super.nextDrawable()
    }

    /// EDR можно включить только с главного потока.
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread { super.wantsExtendedDynamicRangeContent = newValue }
            else { DispatchQueue.main.sync { super.wantsExtendedDynamicRangeContent = newValue } }
        }
    }
}

/// UIView, в слой которого mpv рисует сам (wid + gpu-next + MoltenVK).
final class MPVView: UIView {
    override class var layerClass: AnyClass { MPVLayer.self }
    var videoLayer: MPVLayer { layer as! MPVLayer }
    var onResize: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .black
        videoLayer.framebufferOnly = true
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = window?.screen.scale ?? traitCollection.displayScale
        videoLayer.contentsScale = scale
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard size != videoLayer.drawableSize else { return }
        videoLayer.drawableSize = size
        onResize?()
    }
}

/// Второй движок, на libmpv: MKV, AVI, WebM и другое, что не открывает AVPlayer.
/// Свойства берутся из наблюдений: синхронный вызов mpv с главного потока может зависнуть.
@MainActor
final class MPVEngine: PlayerEngine {
    var onEvent: ((EngineEvent) -> Void)?
    let view = MPVView(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
    var videoView: UIView { view }

    private(set) var core: MPVCore?
    private let reader = DispatchQueue(label: "app.onemore.mpv-reader", qos: .userInitiated)
    let gain = GainDriver()
    /// Дорожки с субтитрами-картинками: их показывает mpv.
    private var pictureSubtitles: Set<Int> = []

    private var url: URL?
    private var time = 0.0
    private(set) var duration = 0.0
    private(set) var isPlaying = false
    private var size = CGSize.zero
    private var ready = false
    /// События прежнего файла, пока новый не открыт, не считаются.
    private var opening = false
    private var generation = 0
    private var nightOn = false
    private var audioTrack: Int?
    /// Разбор звука для ночного режима: другой файл или выключение его прерывают.
    private var analysis: Task<AudioAnalysis, Error>?

    /// Одна перемотка в пути, следующая ждёт.
    private var seekTarget: Double?
    private var pendingSeek: (Double, Bool)?
    private static let seekID: UInt64 = 1
    /// Дорожки, выбранные во время перемотки: ставятся после неё.
    /// По порядку: видимость и дорожку mpv получает так, как их просили.
    private var laterTracks: [(name: String, value: String)] = []
    /// Сколько точек снизу закрывает панель плеера (без безопасной зоны).
    private var controlsCover = 0.0

    var currentTime: Double { pendingSeek?.0 ?? seekTarget ?? time }
    var isSeeking: Bool { seekTarget != nil }
    var media: EngineMedia? { url.map { .file($0) } }
    var pictureInPictureLayer: AVPlayerLayer? { nil }
    var clipAudioTrack: Int32? { nil }
    var nightSoundUnsupported: Bool { false }

    var speed = 1.0 { didSet { core?.set("speed", String(speed)) } }
    /// Громкость mpv кубическая, а у AVPlayer линейная: ведут себя одинаково.
    var volume = 1.0 { didSet { core?.set("volume", String(cbrt(min(max(volume, 0), 1)) * 100)) } }

    static let options: [(String, String)] = [
        // Чужие настройки, скрипты и сеть плееру не нужны.
        ("config", "no"), ("load-scripts", "no"), ("ytdl", "no"), ("osc", "no"),
        ("input-default-bindings", "no"), ("input-vo-keyboard", "no"),
        ("terminal", "no"), ("access-references", "no"),
        ("demuxer-lavf-o", "protocol_whitelist=[file,crypto,data]"),
        ("vo", "gpu-next"), ("gpu-api", "vulkan"), ("gpu-context", "moltenvk"),
        ("hwdec", "videotoolbox"), ("keep-open", "yes"), ("idle", "yes"), ("pause", "yes"),
        // Внешние субтитры ищет и рисует само приложение.
        ("sub-auto", "no"), ("audio-file-auto", "no"), ("audio-pitch-correction", "yes"),
        // Встроенные субтитры выключены, пока их не выберут. Текст рисует приложение своей строкой
        // (mpv отдаёт его свойством sub-text), mpv рисует только картинки (PGS, DVD, DVB) в пределах кадра.
        ("sid", "no"), ("sub-visibility", "no"), ("sub-use-margins", "no"), ("sub-ass-force-margins", "no"),
        ("osd-level", "0"), ("osd-bar", "no"),
    ] + MPVOffline.noScripts

    /// Без каталога кэша шейдеры собираются заново при каждом запуске.
    private static let cache: [(String, String)] = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("mpv-shaders")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return [("gpu-shader-cache", "yes"), ("gpu-shader-cache-dir", dir.path)]
    }()

    init?(extra: [(String, String)] = []) {
        let observed: [(String, mpv_format)] = [
            ("time-pos", MPV_FORMAT_DOUBLE), ("duration", MPV_FORMAT_DOUBLE),
            ("eof-reached", MPV_FORMAT_FLAG), ("dwidth", MPV_FORMAT_DOUBLE), ("dheight", MPV_FORMAT_DOUBLE),
            ("sub-text", MPV_FORMAT_STRING),
        ]
        final class Box: @unchecked Sendable { weak var engine: MPVEngine? }
        let box = Box()
        guard let core = MPVCore(options: Self.options + Self.cache + extra, wid: view.videoLayer, log: "no", observe: observed, handler: { event in
            DispatchQueue.main.async { box.engine?.handle(event) }
        }) else { return nil }
        self.core = core
        box.engine = self
        view.onResize = { [weak self] in self?.matchOutput() }
    }

    deinit { core?.quit() }

    private var nudged = false
    /// Растёт при каждой новой проверке: прежняя прекращается.
    private var sizeCheck = 0

    /// MoltenVK не сообщает mpv о новом размере слоя: вывод остаётся прежнего размера, и картинка
    /// встаёт не на место. Поэтому после открытия и каждой смены размера несколько секунд сверяется,
    /// под какой размер mpv разложил картинку; пока не тот, едва заметная смена пропорций заставляет
    /// перенастроить вывод. Один толчок может пропасть (поворот во время открытия), поэтому проверка повторяется.
    private func matchOutput() {
        sizeCheck += 1
        checkOutput(sizeCheck, left: 30)
    }

    private func checkOutput(_ check: Int, left: Int) {
        guard left > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, check == sizeCheck, let core else { return }
            let wanted = view.videoLayer.drawableSize
            reader.async { [weak self] in
                let width = core.double("osd-dimensions/w"), height = core.double("osd-dimensions/h")
                DispatchQueue.main.async {
                    guard let self, check == self.sizeCheck else { return }
                    if self.ready, self.size.height > 0, width != Double(wanted.width) || height != Double(wanted.height) {
                        self.nudged.toggle()
                        self.core?.set("video-aspect-override", self.nudged ? String(format: "%.6f", self.size.width / self.size.height * 1.001) : "-1")
                    }
                    self.checkOutput(check, left: left - 1)
                }
            }
        }
    }

    private func handle(_ event: MPVCore.Event) {
        if case .fileLoaded = event {
            opening = false
            // Показ мог и не начаться: ни кадра, ни конца файла.
            if url != nil { checkPlayable(after: 5) }
            return
        }
        if case .endFile(let error) = event {
            // Без ошибки, но и без единого кадра: тоже отказ. Конец прежнего файла приходит, пока opening.
            guard url != nil, error != nil || (!opening && !ready) else { return }
            fail()
            return
        }
        guard !opening, url != nil else { return }
        switch event {
        case .property(let name, let value):
            switch name {
            case "time-pos": if let v = value as? Double { time = max(0, v); if ready { onEvent?(.time) } }
            case "duration": duration = value as? Double ?? 0
            case "sub-text": onEvent?(.subtitle((value as? String).flatMap(Self.plainSubtitle)))
            case "eof-reached":
                // Конец сразу и без длины: это не досмотренное видео, а пустой файл.
                if value as? Bool == true, ready, duration < 0.1 { fail(); return }
                if value as? Bool == true, ready, isPlaying {
                    isPlaying = false
                    core?.set("pause", "yes")
                    onEvent?(.playingChanged)
                    onEvent?(.ended)
                }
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
            if seekTarget == nil { applyLaterTracks() }
            if ready { onEvent?(.time) } else { checkPlayable() }
        case .commandFailed(let id, let message):
            if id == Self.seekID { seekTarget = nil; pendingSeek = nil; applyLaterTracks() }
            NSLog("mpv: команда не выполнена: %@", message)
        case .fileLoaded, .endFile, .log, .shutdown:
            break
        }
    }

    /// Готово, только если декодер выдал хоть кадр или звук: у файла из одних заголовков показ
    /// «начинается» и без них, и вместо карточки ошибки появлялась карточка конца видео.
    private func checkPlayable(after delay: Double = 0) {
        guard let core else { return }
        let current = generation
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
                // После отказа url пуст: второй ответ по той же загрузке не нужен.
                guard let self, current == self.generation, !self.ready, self.url != nil else { return }
                guard decoded else { self.fail(); return }
                self.ready = true
                self.onEvent?(.ready(duration: self.duration, size: self.size))
                self.matchOutput()
                self.warnIfSilent()
                self.onEvent?(.time)
            }
        }
    }

    private func fail() {
        opening = false
        isPlaying = false
        url = nil
        let text = String(localized: "Не удалось открыть видео: файл повреждён или его кодек не поддерживается.")
        core?.command(["stop"])
        onEvent?(.failed(text))
    }

    /// Текст реплики без разметки ASS и HTML, переносы строк остаются.
    nonisolated static func plainSubtitle(_ raw: String) -> String? {
        let text = raw
            .replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
            .replacingOccurrences(of: "</?(i|b|u|s|font)( [^>]*)?>", with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Дорожка есть, а декодера для неё нет: картинка идёт без звука, об этом надо сказать.
    private func warnIfSilent() {
        guard let core else { return }
        let current = generation
        reader.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            let hasTrack = (core.string("track-list") ?? "").contains("\"type\":\"audio\"")
            // Нет длины или ни кадра, ни звука: от файла остался один заголовок.
            let sound = core.string("audio-params/format") != nil
            let empty = (core.double("duration") ?? 0) < 0.1 || (!sound && core.string("video-params/w") == nil)
            guard empty || !sound else { return }
            guard empty || hasTrack else { return }
            DispatchQueue.main.async {
                guard let self, current == self.generation else { return }
                if empty { self.fail(); return }
                self.onEvent?(.warning(String(localized: "iPhone не воспроизводит звук этого файла. Видео пойдёт без звука")))
            }
        }
    }

    func load(_ source: MediaSource) {
        reset()
        // Только локальные файлы: сетевые адреса сюда не доходят.
        guard let file = source.fileURL else {
            onEvent?(.failed(String(localized: "Не удалось открыть видео: файл повреждён или его кодек не поддерживается.")))
            return
        }
        url = file
        opening = true
        core?.set("pause", "yes")
        core?.set("vid", "auto")
        core?.set("aid", "auto")
        core?.set("sid", "no")
        core?.set("sub-visibility", "no")
        core?.command(["loadfile", file.path, "replace"])
        // Обрезанный или чужой файл может не дать ни кадра, ни ошибки: не крутить вечно.
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, current == generation, !ready, url != nil else { return }
            fail()
        }
    }

    func unload() {
        reset()
        core?.command(["stop"])
    }

    private func reset() {
        generation += 1
        sizeCheck += 1
        gain.stop()
        analysis?.cancel()
        analysis = nil
        url = nil
        ready = false
        nudged = false
        isPlaying = false
        nightOn = false
        audioTrack = nil
        pictureSubtitles = []
        core?.set("video-aspect-override", "-1")
        seekTarget = nil
        pendingSeek = nil
        laterTracks = []
        core?.set("sub-pos", "100")
        time = 0
        duration = 0
        size = .zero
    }

    func shutdown() { shutdown(completion: nil) }

    /// Асинхронно: уничтожение mpv может ждать главный поток, блокировать его нельзя.
    func shutdown(completion: (() -> Void)?) {
        onEvent = nil
        reset()
        guard let core else { completion?(); return }
        self.core = nil
        core.quit(completion: completion)
    }

    func play() {
        guard url != nil else { return }
        if duration > 0 && currentTime >= duration - 0.05 { seek(to: 0, exact: true) }
        isPlaying = true
        core?.set("pause", "no")
        onEvent?(.playingChanged)
    }

    func pause() {
        isPlaying = false
        core?.set("pause", "yes")
        onEvent?(.playingChanged)
    }

    func seek(to target: Double, exact: Bool) {
        guard url != nil else { return }
        let target = max(0, duration > 0 ? min(target, duration) : target)
        gain.jump(to: target)
        if seekTarget != nil { pendingSeek = (target, exact); return }
        seekTarget = target
        core?.command(["seek", String(target), exact ? "absolute+exact" : "absolute+keyframes"], id: Self.seekID)
    }

    func step(frames: Int) {
        pause()
        core?.command([frames < 0 ? "frame-back-step" : "frame-step"])
    }

    func tracks() async -> TrackList {
        guard let core, url != nil else { return TrackList() }
        let locale = AppLanguage.locale
        let (list, pictures): (TrackList, Set<Int>) = await withCheckedContinuation { done in
            reader.async {
                var list = TrackList()
                var pictures: Set<Int> = []
                for i in 0..<Int(core.double("track-list/count") ?? 0) {
                    let p = "track-list/\(i)/"
                    guard let type = core.string(p + "type"), let id = core.string(p + "id").flatMap(Int.init) else { continue }
                    let language = core.string(p + "lang")
                    let name = core.string(p + "title")
                        ?? language.flatMap { locale.localizedString(forLanguageCode: $0) }
                        ?? String(localized: "Дорожка \(id)")
                    let selected = core.string(p + "selected") == "yes"
                    let option = TrackOption(id: id, name: name, language: language)
                    if type == "audio" { list.audio.append(option); if selected { list.selectedAudio = id } }
                    if type == "sub" {
                        list.subtitles.append(option)
                        if selected { list.selectedSubtitle = id }
                        let codec = core.string(p + "codec") ?? ""
                        if ["pgs", "dvd_sub", "dvb_sub", "xsub"].contains(where: codec.contains) { pictures.insert(id) }
                    }
                }
                done.resume(returning: (list, pictures))
            }
        }
        pictureSubtitles = pictures
        liftSubtitles()
        audioTrack = list.selectedAudio
        return list
    }

    func selectAudio(_ id: Int) {
        choose("aid", String(id))
        audioTrack = id
        if nightOn { Task { _ = await setNightSound(true) } }
    }

    func selectSubtitle(_ id: Int?) {
        let picture = id.map(pictureSubtitles.contains) == true
        let sid = id.map(String.init) ?? "no"
        // mpv рисует только картинки: включать после смены дорожки, выключать до неё,
        // иначе на миг мелькнёт прежняя текстовая реплика поверх строки приложения.
        if picture {
            choose("sid", sid)
            choose("sub-visibility", "yes")
        } else {
            choose("sub-visibility", "no")
            choose("sid", sid)
        }
        if id == nil || picture { onEvent?(.subtitle(nil)) }
        if id != nil { rereadPausedSubtitles() }
    }

    /// На паузе реплика новой дорожки может так и не прийти. Точная перемотка на то же место перечитывает
    /// субтитры. Не сразу: вместе со сменой дорожки она ушла бы на ключевой кадр.
    private func rereadPausedSubtitles() {
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, current == generation, ready, !isPlaying, seekTarget == nil, duration > 0 else { return }
            seek(to: currentTime, exact: true)
        }
    }

    func setControlsCover(_ points: Double) {
        controlsCover = points
        // Поворот: размеры вида обновятся на следующем такте.
        DispatchQueue.main.async { [weak self] in self?.liftSubtitles() }
    }

    /// Субтитры-картинки стоят в кадре: пока панель видна, поднимаем их над полосой.
    private func liftSubtitles() {
        let view = videoView.bounds.size
        var lift = 0.0
        if controlsCover > 0, view.height > 0, size.width > 0, size.height > 0 {
            let picture = min(view.height, view.width * size.height / size.width)
            let cover = controlsCover + Double(videoView.window?.safeAreaInsets.bottom ?? 0)
            lift = max(0, cover - Double(view.height - picture) / 2) / Double(view.height)
        }
        core?.set("sub-pos", String(Int((100 - lift * 100).rounded())))
    }

    /// Перемотка, отданная mpv сразу после смены дорожки, садится на следующий ключевой кадр:
    /// поэтому дорожка, выбранная во время перемотки, ждёт её конца.
    private func choose(_ name: String, _ value: String) {
        laterTracks.removeAll { $0.name == name }
        if seekTarget != nil { laterTracks.append((name, value)) } else { core?.set(name, value) }
    }

    private func applyLaterTracks() {
        for track in laterTracks { core?.set(track.name, track.value) }
        laterTracks = []
    }

    /// Звук разбирается весь заранее, дальше по огибающей ставится усиление (как на Mac).
    func setNightSound(_ on: Bool) async -> Bool {
        nightOn = on
        analysis?.cancel()
        analysis = nil
        guard on else { gain.stop(); return true }
        guard let url else { return false }
        let current = generation
        let track = audioTrack
        let task = Task { try await MPVAnalysis.analyze(url, track: track) }
        analysis = task
        let result = try? await task.value
        // Пока ждали, начали другое: этот разбор уже не нужен и отказом не считается.
        guard current == generation, analysis == task else { return true }
        // nil: дорожка ещё не была названа, разобрана та, что играет по умолчанию.
        guard let result, nightOn, track == nil || track == audioTrack else { return false }
        gain.set(core: core, curve: GainCurve(peaks: result.peaks), fade: 1, volume: 1)
        return true
    }

    /// Паузу при уходе в фон ставит сам экран плеера.
    func setBackgroundPlayback(_ allowed: Bool) {}

    /// В фоне рисовать нельзя: видеодорожка выключается, звук идёт дальше.
    func setVideoAttached(_ attached: Bool) {
        guard url != nil else { return }
        core?.set("vid", attached ? "auto" : "no")
        if attached { matchOutput() }
    }
}

/// Разбор всего звука файла для «Без тишины» и «Ночного звука»; один раз на файл за запуск.
enum MPVAnalysis {
    struct Failure: Error {}
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: AudioAnalysis] = [:]

    private static func cached(_ key: String) -> AudioAnalysis? {
        lock.lock(); defer { lock.unlock() }
        return cache[key]
    }

    private static func keep(_ value: AudioAnalysis, _ key: String) {
        lock.lock(); defer { lock.unlock() }
        if cache.count > 3 { cache.removeAll() }
        cache[key] = value
    }

    static func analyze(_ url: URL, track: Int? = nil) async throws -> AudioAnalysis {
        let key = "\(url.path)|\(track ?? 1)"
        if let value = cached(key) { return value }
        let cancel = MPVOffline.Flag()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .utility) {
                var builder = AudioAnalysis.Builder()
                guard MPVOffline.audio(url: url, track: track, cancel: cancel, chunk: { builder.append($0) }) else {
                    throw Failure()
                }
                let result = builder.finish()
                keep(result, key)
                return result
            }.value
        } onCancel: { cancel.set() }
    }
}
