import AppKit
import PlayerCore

/// Разбор звука, ночной звук, тишина, таймер сна, заставка, «Напомнить» и плашки.
extension PlayerModel {
    // MARK: плашки (порядок как на iPhone: BannerBoard из PlayerCore)

    func post(_ kind: BannerKind, duration: Double?) {
        var copy = banners
        copy.post(kind, duration: duration, now: now)
        if copy != banners { banners = copy }
    }

    func unpost(_ kind: BannerKind) {
        guard banners.contains(kind) else { return }
        var copy = banners
        copy.remove(kind, now: now)
        banners = copy
    }

    func noticeText(_ kind: BannerKind) -> (text: String, button: String?) {
        switch kind {
        case .skipIntro: return ("", L("key.skipIntro"))
        case .returnPoint: return ("", L("notice.return", TimeFormat.clock(returnTarget ?? 0)))
        case .sleptAfter: return (L("notice.slept", TimeFormat.clock(sleptTarget ?? 0)), L("notice.sleptGo"))
        case .recap: return ("", L("key.recap"))
        default: return (L("notice.analyzing"), nil)
        }
    }

    func noticeKey(_ kind: BannerKind) -> String? {
        switch kind {
        case .skipIntro: return KeyMap.binding(.skipIntro).label
        case .returnPoint: return KeyMap.binding(.undoJump).label
        case .recap: return KeyMap.binding(.recap).label
        default: return nil
        }
    }

    func acceptNotice(_ kind: BannerKind) {
        switch kind {
        case .skipIntro: skipIntro()
        case .returnPoint: undoJump()
        case .sleptAfter:
            if let target = sleptTarget { unpost(.sleptAfter); seek(to: target, exact: true) }
        case .recap: showRecap()
        default: break
        }
    }

    // MARK: разбор звука

    func toggleNightSound() {
        guard ready else { return }
        userTouched()
        nightSound.toggle()
        defaults.set(nightSound, forKey: "nightSound")
        flash(L(nightSound ? "flash.nightOn" : "flash.nightOff"), seconds: 2.5)
        needAnalysis()
        updateGain()
    }

    func toggleSkipSilence() {
        guard ready else { return }
        userTouched()
        skipSilence.toggle()
        defaults.set(skipSilence, forKey: "skipSilence")
        flash(L(skipSilence ? "flash.silenceOn" : "flash.silenceOff"), seconds: 2.5)
        needAnalysis()
    }

    /// Один разбор на видео и дорожку; готовый лежит в кэше по содержимому файла.
    func needAnalysis() {
        if !nightSound && !skipSilence { unpost(.hint); return }
        guard ready, let url, analysis == nil else { return }
        if analysisCancel != nil { post(.hint, duration: nil); return }
        let flag = Offline.Flag()
        analysisCancel = flag
        post(.hint, duration: nil)
        let track = tracks.selectedAudio, folder = analysisFolder
        Thread.detachNewThread { [weak self] in
            if flag.value { return }
            let content = ContentKey.read(url) ?? url.lastPathComponent
            let name = content.replacingOccurrences(of: "/", with: "_").suffix(120)
            let file = folder.appendingPathComponent("\(name)-\(track ?? 0).plist")
            var result = AudioAnalysis.load(file)
            if result == nil {
                var builder = AudioAnalysis.Builder()
                if Offline.audio(url: url, track: track, cancel: flag, chunk: { builder.append($0) }) {
                    result = builder.finish()
                    if !flag.value { result?.save(file) }
                }
            }
            let curve = result.map { GainCurve(peaks: $0.peaks) }
            DispatchQueue.main.async {
                guard let self, self.analysisCancel === flag, !flag.value else { return }
                self.analysisCancel = nil
                self.unpost(.hint)
                guard let result, let curve else {
                    self.flash(L("flash.analysisFailed"), seconds: 3)
                    return
                }
                self.silentSpans = result.spans
                self.gainCurve = curve
                self.analysis = result
                self.updateGain()
                if self.nightSound { self.flash(L("flash.nightReady"), seconds: 2) }
            }
        }
    }

    func cancelAnalysis() {
        analysisCancel?.set()
        analysisCancel = nil
        analysis = nil
        gainCurve = nil
        silentSpans = []
        unpost(.hint)
        updateGain()
    }

    func updateGain() {
        gain.set(core: engine.core, curve: nightSound ? gainCurve : nil, fade: fade, volume: volume)
    }

    func skipSilenceIfNeeded(_ time: Double) {
        guard skipSilence, isPlaying, replayIdle, overlay == nil, !engine.isSeeking,
              let span = SilenceSkip.span(at: time, in: silentSpans) else { return }
        skippedSeconds += span.end - time
        engine.seek(to: span.end, exact: true)
        gain.jump(to: span.end)
        flash(L("flash.silence", TimeFormat.clock(skippedSeconds)), seconds: 2)
    }

    // MARK: вернуться после прыжка

    func noteJump(from: Double, to: Double) {
        guard abs(to - from) > 30 else { return }
        returnTarget = from
        unpost(.returnPoint)
        post(.returnPoint, duration: 8)
    }

    func undoJump() {
        guard ready, let target = returnTarget else { return }
        returnTarget = nil
        unpost(.returnPoint)
        seek(to: target, exact: true, jump: false)
    }

    // MARK: заставка

    func markIntroStart() {
        guard ready else { return }
        userTouched()
        introStart = position
        // Отметка в один заход: конец ставится из этой же плашки, она ждёт.
        offer(ActionNotice(text: L("flash.introStart", TimeFormat.clock(position)), button: L("key.introEnd"),
                           key: KeyMap.binding(.introEnd).label, end: nil) { [weak self] in self?.markIntroEnd() })
    }

    func markIntroEnd() {
        guard ready, let folder = memoryKey else { return }
        userTouched()
        guard let start = introStart, let marker = IntroMarker(start: start, end: position) else {
            flash(L("flash.introOrder"), seconds: 2.5)
            return
        }
        introStart = nil
        actionNotice = nil
        intro = marker
        // Только что отмеченная заставка сама не перепрыгивается.
        introSkipper = IntroSkipper()
        _ = introSkipper.autoSkipTarget(marker: marker, position: marker.start, enabled: true)
        store.setIntro(marker, folder: folder)
        store.save()
        flash(L("flash.introDone"), seconds: 3)
        updateIntro(position)
    }

    func removeIntro() {
        guard let folder = memoryKey else { return }
        intro = nil
        unpost(.skipIntro)
        store.setIntro(nil, folder: folder)
        store.save()
        flash(L("flash.introRemoved"))
    }

    func updateIntro(_ time: Double) {
        if let target = introSkipper.autoSkipTarget(marker: intro, position: time, enabled: autoSkipIntro) {
            engine.seek(to: target, exact: true)
            flash(L("flash.introSkipped"), seconds: 2.5)
            unpost(.skipIntro)
            return
        }
        if intro?.contains(time) == true {
            if !banners.contains(.skipIntro) { post(.skipIntro, duration: nil) }
        } else {
            unpost(.skipIntro)
        }
    }

    func skipIntro() {
        guard banners.current == .skipIntro, let intro else { return }
        unpost(.skipIntro)
        seek(to: intro.end, exact: true, jump: false)
    }

    // MARK: «Напомнить, что было»

    func showRecap() {
        guard ready, let url else { return }
        let at = recapPosition ?? position
        let times = Recap.times(before: at)
        guard !times.isEmpty else { return }
        unpost(.recap)
        show(.recap, index: 0)
        guard overlay == .recap else { return }
        pause()
        recapTimes = times
        recapImages = [:]
        let flag = Offline.Flag()
        mapFlag = flag
        let current = generation
        Thread.detachNewThread { [weak self] in
            Offline.frames(url: url, count: times.count, times: times, cancel: flag) { index, image, _ in
                if flag.value { return false }
                DispatchQueue.main.async {
                    guard let self, !flag.value, self.generation == current else { return }
                    self.recapImages[index] = image
                }
                return true
            }
        }
    }

    // MARK: таймер сна

    var sleepRemaining: Double? {
        sleep.remaining(now: now, videoLeft: (duration - position) / max(engine.speed, 0.1))
    }

    func setSleep(_ mode: SleepTimer.Mode) {
        userTouched()
        sleep.set(mode, now: now)
        fade = 1
        noteActivity()
        updateGain()
        switch mode {
        case .off: flash(L("flash.sleepOff"))
        case .minutes(let m): flash(L("flash.sleepOn", m), seconds: 2.5)
        case .endOfVideo: flash(L("flash.sleepEnd"), seconds: 2.5)
        }
    }

    /// Клавиша или движение мыши: запомнить место, а во время затухания добавить 15 минут.
    func userActivity() {
        if sleepDetect, sleep.isOn, let left = sleepRemaining, left < SleepTimer.fadeSeconds, isPlaying {
            sleep.extend(now: now)
            fade = 1
            updateGain()
            flash(L("flash.sleepMore"), seconds: 2.5)
        }
        noteActivity()
    }

    func noteActivity() {
        guard let url, ready else { return }
        lastAction.note(id: url.path, position: position)
    }

    func tickSleep() {
        guard sleep.isOn, let left = sleepRemaining else { return }
        // «До конца видео» на паузе не гаснет.
        let new = isPlaying && sleepDetect ? SleepTimer.fade(remaining: left) : 1
        if abs(new - fade) > 0.001 {
            fade = new
            updateGain()
        }
        if left <= 0, sleep.mode != .endOfVideo { expireSleep() }
    }

    func expireSleep() {
        sleep.set(.off, now: now)
        if sleepDetect, let url, ready {
            let touched = lastAction.id == url.path ? lastAction.position : 0
            if let slept = SleepMemory.sleptAfter(lastAction: touched, stoppedAt: position) {
                store.update(url.path) { $0.sleptAfter = slept }
                store.save()
            }
        }
        pause()
        save()
        fade = 1
        updateGain()
        flash(L("flash.sleepDone"), seconds: 5)
    }

    // MARK: мини-окно и настройки

    func toggleCompact() {
        userTouched()
        closeOverlay()
        onToggleCompact?()
    }

    func applySubtitleLook() {
        engine.core?.set("sub-border-style", subtitleBox ? "background-box" : "outline-and-shadow")
        engine.core?.set("sub-back-color", subtitleBox ? "#B0000000" : "#00000000")
    }
}
