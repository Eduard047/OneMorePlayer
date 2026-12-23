import SwiftUI
import UIKit
import PlayerCore

extension PlayerModel {
    // MARK: «Что он сказал?»

    func sayAgain() {
        guard duration > 0 else { return }
        userTouched()
        nextCard = nil
        let plan = Replay.plan(position: engine.currentTime, timeline: timeline, previous: replay)
        // Второму движку дорожка отдаётся после перемотки, иначе та садится на следующий ключевой кадр.
        var afterSeek: Int?
        if replay == nil && timeline == nil && !trackList.subtitles.isEmpty && trackList.selectedSubtitle == nil {
            // У второго движка дорожка берётся на языке телефона.
            var id = trackList.subtitles.first?.id
            if case .file = engine.media {
                // Дорожки помечены тремя буквами (eng), язык телефона двумя.
                id = trackList.subtitles.first {
                    $0.language.flatMap { Locale.LanguageCode($0).identifier(.alpha2) } == AppLanguage.subtitles
                }?.id ?? id
                afterSeek = id
            } else {
                engine.selectSubtitle(id)
            }
            replayEnabledEmbedded = true
        }
        replay = plan
        userChosePlace()
        engine.speed = effectiveSpeed
        engine.seek(to: plan.start, exact: true)
        if let afterSeek { engine.selectSubtitle(afterSeek) }
        position = plan.start
        if !engine.isPlaying { engine.play() }
        updateSubtitle(plan.start)
        Haptics.light()
        flash(String(localized: "«Что он сказал?» · 0,8×"))
    }

    func updateReplay(_ time: Double) {
        guard let plan = replay, scrub == nil, barScrub == nil else { return }
        if Replay.isFinished(plan, position: time) || Replay.wasLeft(plan, position: time) {
            endReplay()
        }
    }

    /// Скорость и субтитры возвращаются сами.
    func endReplay() {
        guard replay != nil else { return }
        replay = nil
        engine.speed = effectiveSpeed
        if replayEnabledEmbedded {
            engine.selectSubtitle(nil)
            replayEnabledEmbedded = false
        }
        updateSubtitle(engine.currentTime)
        updateNowPlaying()
    }

    // MARK: скорость

    func setSpeed(_ value: Double) {
        userTouched()
        let speed = SpeedRules.snap(value)
        // Лекции на 1,5× не должны ускорять фильмы: в папке скорость своя.
        if memoryKey != nil { remember { $0.speed = speed } } else { settings.speed = speed }
        engine.speed = effectiveSpeed
        updateNowPlaying()
    }

    // MARK: дорожки и субтитры

    func loadTracksAndSubtitles() {
        let current = generation
        let id = item.id
        Task {
            let list = await engine.tracks()
            guard current == generation else { return }
            trackList = list
            applyFolderTracks()
            let state = store.state(id)
            if let name = state.subtitleFile,
               let data = try? Data(contentsOf: Self.subtitleDirectory.appendingPathComponent(name)) {
                let cues = SubtitleParser.parse(data)
                if !cues.isEmpty {
                    attachSubtitles(cues)
                    return
                }
            }
            findSubtitles(current)
        }
    }

    /// Дорожки, выбранные в этой папке, если они есть и у этого файла.
    private func applyFolderTracks() {
        let memory = folderMemory
        if !audioChosen,
           let id = TrackMatch.best(candidates(trackList.audio), language: memory.audioLanguage, name: memory.audioName),
           id != trackList.selectedAudio {
            engine.selectAudio(id)
            trackList.selectedAudio = id
        }
        guard !subtitlesChosen else { return }
        if memory.subtitlesOn == false {
            engine.selectSubtitle(nil)
            trackList.selectedSubtitle = nil
        } else if let id = rememberedSubtitle() {
            engine.selectSubtitle(id)
            trackList.selectedSubtitle = id
            externalSubtitlesOn = false
        }
    }

    private func candidates(_ tracks: [TrackOption]) -> [TrackMatch.Candidate] {
        tracks.map { TrackMatch.Candidate(id: $0.id, language: $0.language, name: $0.name) }
    }

    private func rememberedSubtitle() -> Int? {
        guard folderMemory.wantsEmbeddedSubtitles else { return nil }
        return TrackMatch.best(candidates(trackList.subtitles), language: folderMemory.subtitleLanguage,
                               name: folderMemory.subtitleName)
    }

    /// Файл с тем же именем рядом с видео или в папке subs, если к этой папке есть доступ.
    private func findSubtitles(_ current: Int) {
        guard case .file(let url) = item.source else { return }
        Task {
            let cues = await Task.detached(priority: .userInitiated) { () -> [SubtitleCue] in
                guard let file = SubtitleMatch.find(for: url, language: AppLanguage.subtitles),
                      let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size <= SubtitleMatch.maximumBytes,
                      let data = try? Data(contentsOf: file) else { return [] }
                return SubtitleParser.parse(data)
            }.value
            guard current == generation, !closed, !cues.isEmpty, timeline == nil, !subtitlesChosen else { return }
            attachSubtitles(cues)
        }
    }

    /// Свой сдвиг видео важнее сдвига папки. Где субтитры выключены или выбрана встроенная
    /// дорожка, файл лежит наготове, но не показывается.
    private func attachSubtitles(_ cues: [SubtitleCue]) {
        let own = store.state(item.id).subtitleOffset
        timeline = SubtitleTimeline(cues: cues, offset: own != 0 ? own : folderMemory.subtitleShift ?? 0)
        if subtitlesChosen || (folderMemory.subtitlesOn != false && rememberedSubtitle() == nil) {
            showExternalSubtitles()
        }
    }

    func remember(_ change: (inout FolderMemory) -> Void) {
        guard let memoryKey else { return }
        var memory = folderMemory
        change(&memory)
        guard memory != folderMemory else { return }
        folderMemory = memory
        store.setFolderMemory(memory, folder: memoryKey)
        store.save()
    }

    static var subtitleDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("subtitles", isDirectory: true)
    }

    func loadSubtitleFile(_ url: URL) {
        userTouched()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            flash(String(localized: "Не получилось прочитать файл субтитров"), seconds: 3)
            return
        }
        let cues = SubtitleParser.parse(data)
        guard !cues.isEmpty else {
            flash(String(localized: "В файле не нашлось реплик. Нужен SRT или VTT."), seconds: 3)
            return
        }
        subtitlesChosen = true
        remember {
            $0.subtitlesOn = true
            $0.subtitleLanguage = nil
            $0.subtitleName = nil
        }
        let shift = folderMemory.subtitleShift ?? 0
        // Копия в папке приложения: субтитры откроются и в следующий раз.
        let ext = MediaSupport.fileExtension(url.lastPathComponent)
        let name = UUID().uuidString + "." + (ext.isEmpty ? "srt" : ext)
        let directory = Self.subtitleDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if (try? data.write(to: directory.appendingPathComponent(name))) != nil {
            if let old = store.state(item.id).subtitleFile {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(old))
            }
            store.update(item.id) {
                $0.subtitleFile = name
                $0.subtitleOffset = shift
            }
            store.save()
        }
        timeline = SubtitleTimeline(cues: cues, offset: shift)
        showExternalSubtitles()
        hint("lines", String(localized: "Поиск по репликам: «Ещё» → «Дополнительно»"))
    }

    func chooseExternalSubtitles() {
        userTouched()
        subtitlesChosen = true
        remember {
            $0.subtitlesOn = true
            $0.subtitleLanguage = nil
            $0.subtitleName = nil
        }
        showExternalSubtitles()
    }

    private func showExternalSubtitles() {
        engine.selectSubtitle(nil)
        trackList.selectedSubtitle = nil
        replayEnabledEmbedded = false
        externalSubtitlesOn = true
        updateSubtitle(engine.currentTime)
    }

    func chooseEmbeddedSubtitles(_ id: Int?) {
        userTouched()
        replayEnabledEmbedded = false
        externalSubtitlesOn = false
        engine.selectSubtitle(id)
        trackList.selectedSubtitle = id
        subtitlesChosen = true
        let track = trackList.subtitles.first { $0.id == id }
        remember {
            $0.subtitlesOn = id != nil
            // «Выключены» не забывает, какую дорожку выбирали.
            if let track {
                $0.subtitleLanguage = track.language
                $0.subtitleName = track.name
            }
        }
        updateSubtitle(engine.currentTime)
    }

    func chooseAudio(_ id: Int) {
        userTouched()
        engine.selectAudio(id)
        trackList.selectedAudio = id
        audioChosen = true
        if let track = trackList.audio.first(where: { $0.id == id }) {
            remember {
                $0.audioLanguage = track.language
                $0.audioName = track.name
            }
        }
    }

    func shiftSubtitles(by seconds: Double) {
        userTouched()
        guard var current = timeline else { return }
        current.offset = ((current.offset + seconds) * 10).rounded() / 10
        timeline = current
        store.update(item.id) { $0.subtitleOffset = current.offset }
        remember { $0.subtitleShift = current.offset }
        store.save()
        updateSubtitle(engine.currentTime)
    }

    func updateSubtitle(_ time: Double) {
        // Повтор показывает файл, только если на экране нет встроенных субтитров.
        let visible = externalSubtitlesOn || (replay != nil && trackList.selectedSubtitle == nil)
        let text = (visible ? timeline?.text(at: time) : nil) ?? embeddedText
        if text != subtitleText { subtitleText = text }
    }

    // MARK: ночной звук

    func toggleNightSound() {
        userTouched()
        settings.nightSound.toggle()
        applyNightSound()
        hint("night", String(localized: "Тихие голоса громче, взрывы тише"))
    }

    func applyNightSound() {
        let on = settings.nightSound
        let current = generation
        Task {
            let ok = await engine.setNightSound(on)
            guard current == generation else { return }
            if !ok {
                settings.nightSound = false
                flash(String(localized: "Ночной звук для этого видео не поддерживается"), seconds: 3)
                return
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if current == generation && engine.nightSoundUnsupported {
                flash(String(localized: "Ночной звук не работает с этой звуковой дорожкой"), seconds: 3)
            }
        }
    }

    // MARK: без тишины

    func toggleSkipSilence() {
        userTouched()
        settings.skipSilence.toggle()
        if settings.skipSilence {
            startSilenceAnalysis()
            hint("silence", String(localized: "Паузы пропускаются — удобно для лекций"))
        } else {
            silenceTask?.cancel()
            silentSpans = []
            silenceState = .off
        }
    }

    func startSilenceAnalysis() {
        guard let media = engine.media else { return }
        silenceTask?.cancel()
        silenceState = .analyzing
        let current = generation
        silenceTask = Task {
            do {
                let spans = try await SilenceAnalyzer.analyze(media)
                guard current == generation, !Task.isCancelled else { return }
                silentSpans = spans
                silenceState = .ready
            } catch {
                guard current == generation, !Task.isCancelled else { return }
                silenceState = .failed
                flash(String(localized: "Не получилось разобрать звук этого видео"), seconds: 3)
            }
        }
    }

    func skipSilenceIfNeeded(_ time: Double) {
        guard settings.skipSilence, silenceState == .ready, isPlaying,
              scrub == nil, barScrub == nil, replay == nil, series == nil,
              let span = SilenceSkip.span(at: time, in: silentSpans) else { return }
        skippedSeconds += span.end - time
        engine.seek(to: span.end, exact: true)
    }

    // MARK: закладки и A–B

    func addBookmark() {
        userTouched()
        let time = engine.currentTime
        if !bookmarks.contains(where: { abs($0 - time) < 1 }) {
            bookmarks.append(time)
            bookmarks.sort()
        }
        if let deleted = deletedBookmark, abs(deleted - time) < 1 { deletedBookmark = nil }
        save()
        flash(String(localized: "Закладка \(TimeFormat.clock(time))"))
    }

    /// Вторая удалённая заменяет первую.
    func removeBookmark(_ time: Double) {
        userTouched()
        bookmarks.removeAll { $0 == time }
        save()
        deletedBookmark = time
        deletedBookmarkEnd = now + 6
        UIAccessibility.post(notification: .announcement,
                             argument: String(localized: "Закладка \(TimeFormat.clock(time)) удалена"))
    }

    func restoreBookmark() {
        userTouched()
        guard let time = deletedBookmark else { return }
        deletedBookmark = nil
        if !bookmarks.contains(where: { abs($0 - time) < 1 }) {
            bookmarks.append(time)
            bookmarks.sort()
        }
        save()
    }

    func setPointA() {
        userTouched()
        abLoop.setA(engine.currentTime)
        clipState = .idle
        hint("clip", String(localized: "Отметьте A и B, чтобы повторять отрезок или вырезать его"))
    }

    func setPointB() {
        userTouched()
        if !abLoop.setB(engine.currentTime) {
            flash(String(localized: "Точка B должна быть позже A"), seconds: 2)
        }
        clipState = .idle
    }

    func clearPoints() {
        userTouched()
        abLoop.clear()
        clipState = .idle
    }

    func exportClip() {
        userTouched()
        guard let media = engine.media, let a = abLoop.a, let b = abLoop.b else { return }
        let audio = engine.clipAudioTrack
        let name = item.name
        let current = generation
        clipState = .working
        Task {
            do {
                let url = try await ClipExporter.export(media, from: a, to: b, name: name, audioTrack: audio)
                if current == generation { clipState = .done(url) } else { keepClip(url) }
            } catch {
                if current == generation {
                    clipState = .failed(error.localizedDescription)
                } else {
                    tell(String(localized: "Не получилось сохранить фрагмент. \(error.localizedDescription)"), title: String(localized: "Не получилось"))
                }
            }
        }
    }

    /// Пока фрагмент вырезался, ушли из плеера или открыли другое видео: кладём в папку приложения.
    private func keepClip(_ url: URL) {
        let manager = FileManager.default
        do {
            let documents = try manager.url(for: .documentDirectory, in: .userDomainMask,
                                            appropriateFor: nil, create: true)
            let name = ClipRules.freeName(url.deletingPathExtension().lastPathComponent, ext: url.pathExtension) {
                manager.fileExists(atPath: documents.appendingPathComponent($0).path)
            }
            try manager.moveItem(at: url, to: documents.appendingPathComponent(name))
            app.library.reload()
            tell(String(localized: "Фрагмент сохранён в папке One More: \(name)"), title: String(localized: "Готово"))
        } catch {
            tell(String(localized: "Не получилось сохранить фрагмент. \(error.localizedDescription)"), title: String(localized: "Не получилось"))
        }
    }

    /// Сообщение там, где человек сейчас: в плеере или уже в библиотеке.
    private func tell(_ text: String, title: String) {
        if closed {
            app.library.notify(title: title, text)
        } else {
            flash(text, seconds: 4)
        }
    }

    func saveClip(_ url: URL) {
        Task {
            do {
                try await PhotoSaver.save(video: url)
                flash(String(localized: "Момент сохранён в «Фото»"))
            } catch {
                flash(error.localizedDescription, seconds: 3)
            }
        }
    }

    // MARK: кадр

    func snapshot() {
        userTouched()
        guard let media = engine.media else { return }
        let time = engine.currentTime
        Task {
            do {
                let image = try await FrameProvider.fullFrame(media: media, at: time)
                try await PhotoSaver.save(image: image)
                flash(String(localized: "Кадр сохранён в «Фото»"))
            } catch {
                flash(error.localizedDescription, seconds: 3)
            }
        }
    }

    func stepFrame(_ count: Int) {
        userTouched()
        userChosePlace()
        engine.step(frames: count)
        position = engine.currentTime
    }

    // MARK: заставка

    func markIntroStart() {
        userTouched()
        pendingIntroStart = engine.currentTime
        // Отметка в один заход: конец ставится из плашки на самом видео, она ждёт.
        sheet = nil
        post(.introEnd, duration: nil)
        UIAccessibility.post(notification: .announcement,
                             argument: String(localized: "Начало заставки \(TimeFormat.clock(engine.currentTime))"))
    }

    func cancelIntroMark() {
        userTouched()
        pendingIntroStart = nil
        dismiss(.introEnd)
    }

    func markIntroEnd() {
        userTouched()
        guard let folderKey,
              let marker = IntroMarker(start: pendingIntroStart ?? intro?.start ?? 0, end: engine.currentTime) else {
            flash(String(localized: "Конец заставки должен быть позже начала"), seconds: 2)
            return
        }
        intro = marker
        pendingIntroStart = nil
        dismiss(.introEnd)
        store.setIntro(marker, folder: folderKey)
        store.save()
        // В этой серии заставку только что смотрели: сразу не перепрыгиваем.
        var skipper = IntroSkipper()
        _ = skipper.autoSkipTarget(marker: marker, position: marker.start, enabled: true)
        introSkipper = skipper
        flash(String(localized: "Готово. В других видео этой папки заставку можно будет пропустить"), seconds: 3)
    }

    func removeIntro() {
        userTouched()
        guard let folderKey else { return }
        intro = nil
        pendingIntroStart = nil
        store.setIntro(nil, folder: folderKey)
        store.save()
        dismiss(.introEnd)
        dismiss(.skipIntro)
    }

    func updateIntro(_ time: Double) {
        guard scrub == nil, barScrub == nil else { return }
        if let target = introSkipper.autoSkipTarget(marker: intro, position: time, enabled: settings.autoSkipIntro) {
            engine.seek(to: target, exact: true)
            flash(String(localized: "Заставка пропущена"))
            return
        }
        let inside = intro?.contains(time) == true
        if inside && !banners.contains(.skipIntro) {
            post(.skipIntro, duration: nil)
        } else if !inside && banners.contains(.skipIntro) {
            dismiss(.skipIntro)
        }
    }

    func skipIntro() {
        userTouched()
        guard let intro else { return }
        dismiss(.skipIntro)
        userSeek(to: intro.end, offerReturn: false)
    }

    // MARK: таймер сна

    func setSleep(_ mode: SleepTimer.Mode) {
        userTouched()
        var timer = sleep
        timer.set(mode, now: now)
        sleep = timer
        applyFade(1)
        if timer.isOn {
            if settings.sleepDetect { shake.start() }
            tickSleep()
            if settings.sleepDetect {
                hint("sleep", String(localized: "Под конец звук затихнет. Касание или встряска добавят 15 минут"))
            }
        } else {
            sleepRemaining = nil
            shake.stop()
        }
    }

    func tickSleep() {
        guard sleep.isOn else { return }
        let videoLeft = duration > 0 ? (duration - position) / max(0.25, effectiveSpeed) : .infinity
        let remaining = sleep.remaining(now: now, videoLeft: videoLeft)
        sleepRemaining = remaining
        guard let remaining else { return }
        if settings.sleepDetect { applyFade(SleepTimer.fade(remaining: remaining)) }
        // «До конца видео» срабатывает по окончании самого видео.
        if remaining <= 0 && sleep.mode != .endOfVideo { expireSleep() }
    }

    func applyFade(_ factor: Double) {
        let volume = userVolume * factor
        if abs(engine.volume - volume) > 0.001 { engine.volume = volume }
        // Пока приложения нет на экране, яркость телефона не наша.
        if inBackground { return }
        if factor < 1 {
            let base = currentBrightness()
            if chosenBrightness == nil { chosenBrightness = base }
            setScreenBrightness(base * CGFloat(factor))
        } else if let chosenBrightness, originalBrightness != nil {
            setScreenBrightness(chosenBrightness)
        }
    }

    func extendSleepIfFading() {
        guard settings.sleepDetect, sleep.isOn, let remaining = sleepRemaining,
              remaining < SleepTimer.fadeSeconds else { return }
        var timer = sleep
        timer.extend(now: now)
        sleep = timer
        sleepRemaining = Double(SleepTimer.extendMinutes * 60)
        applyFade(1)
        flash(String(localized: "Ещё \(SleepTimer.extendMinutes) минут"), seconds: 2)
    }

    func expireSleep() {
        var timer = sleep
        timer.set(.off, now: now)
        sleep = timer
        sleepRemaining = nil
        shake.stop()
        nextCard = nil
        settleLastAction()
        // Таймер мог сработать, пока грузится следующее видео: оно не должно начаться само.
        pauseRequested = true
        engine.pause()
        if settings.sleepDetect, let actionID = lastAction.id {
            if actionID != item.id {
                // Уснул ещё в прошлой серии.
                store.update(actionID) { $0.sleptAfter = lastAction.position }
            } else if let slept = SleepMemory.sleptAfter(lastAction: lastAction.position,
                                                         stoppedAt: engine.currentTime) {
                store.update(item.id) { $0.sleptAfter = slept }
            }
            store.save()
        }
        applyFade(1)
        restoreBrightness()
        chosenBrightness = nil
    }

    func goToSleptPoint() {
        userTouched()
        dismiss(.sleptAfter)
        userSeek(to: sleptTarget, offerReturn: false)
    }

    // MARK: «Напомнить, что было»

    func loadRecap(before time: Double) {
        guard let media = engine.media else { return }
        let current = generation
        let frames = FrameProvider(media: media, maximumSide: 240)
        Task {
            var found: [RecapFrame] = []
            for moment in Recap.times(before: time) {
                if let image = await frames.image(at: moment) {
                    found.append(RecapFrame(time: moment, image: image))
                }
                if current != generation { return }
            }
            guard !found.isEmpty else { return }
            recapFrames = found
            var budget = app.hints
            if budget.claim("recap", alreadyShown: store.data.hintsShown) {
                app.hints = budget
                store.markHint("recap")
                store.save()
                recapHint = String(localized: "Давно не смотрели? Коснитесь кадра, чтобы начать с него")
            }
            post(.recap, duration: 15)
        }
    }

    // MARK: карта и поиск

    func openFrameMap() {
        userTouched()
        guard duration > 0, let media = engine.media else { return }
        if mapFrames == nil { mapFrames = FrameProvider(media: media, maximumSide: 240) }
        sheet = .frameMap
    }

    // MARK: поворот

    func applyOrientation() {
        guard videoSize.width > 0, videoSize.height > 0 else { return }
        Orientation.lock(userOrientation ?? (videoSize.width >= videoSize.height ? .landscape : .portrait))
    }

    func rotate() {
        userTouched()
        sheet = nil
        let mask: UIInterfaceOrientationMask = Orientation.isLandscape ? .portrait : .landscape
        userOrientation = mask
        Orientation.lock(mask)
    }
}
