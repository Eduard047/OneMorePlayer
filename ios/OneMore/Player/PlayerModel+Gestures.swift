import UIKit
import PlayerCore

extension PlayerModel {
    // MARK: касания с экрана

    func setSurface(width: Double, height: Double, insets: EdgeInsetsValue) {
        guard width > 0, height > 0 else { return }
        let resized = width != gestures.width || height != gestures.height
        if resized {
            // Поворот посреди жеста: ничего не применяем.
            cancelGestures()
            // Вызывается при раскладке: без нужды состояние экрана не трогаем.
            if zoom != Zoom() { zoom.reset() }
        }
        gestures.width = width
        gestures.height = height
        safeInsets = insets
        gestures.config.edge = GestureConfig().edge.atLeast(insets)
        if resized { applyFolderZoom() }
    }

    /// В «стойке» видео занимает только верх: масштаб считается по нему.
    func setVideoHeight(_ height: Double?) {
        videoAreaHeight = height
        cancelGestures()
        if zoom != Zoom() { zoom.reset() }
        applyFolderZoom()
    }

    private var videoHeight: Double { videoAreaHeight ?? gestures.height }

    // MARK: клавиатура

    func keySeek(_ side: GestureSide) {
        guard !locked, duration > 0 else { return }
        userTouched()
        let step = settings.step
        userSeek(to: position + Double(side == .right ? step : -step), offerReturn: false)
        flash(TimeFormat.series(side: side, total: step, locale: AppLanguage.locale))
    }

    func keyPlayPause() {
        guard !locked else { return }
        userTouched()
        togglePlay()
    }

    func touch(_ input: TouchInput) {
        if input.phase == .down {
            userTouched()
        }
        prepareGestures()
        perform(gestures.feed(input))
        scheduleGestureTick()
    }

    /// Всё начатое отменяется: скорость, уровни и место возвращаются.
    func cancelGestures() {
        perform(gestures.feed(TouchInput(phase: .cancel, time: now * 1000)))
        scheduleGestureTick()
    }

    private func prepareGestures() {
        gestures.duration = duration > 0 ? duration : .infinity
        gestures.canHold = isPlaying
        gestures.locked = locked
        gestures.config.step = settings.step
    }

    private func scheduleGestureTick() {
        gestureTimer?.invalidate()
        gestureTimer = nil
        guard let deadline = gestures.deadline else { return }
        let delay = max(0.001, deadline / 1000 - now + 0.001)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.prepareGestures()
                self.perform(self.gestures.tick(self.now * 1000))
                self.scheduleGestureTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        gestureTimer = timer
    }

    private func perform(_ commands: [GestureCommand]) {
        for command in commands { perform(command) }
    }

    private func perform(_ command: GestureCommand) {
        // Пока палец ведёт по полосе, жесты на видео не действуют: панель не должна пропасть.
        if barScrub != nil && command != .holdEnd { return }
        switch command {
        case .toggleControls:
            mutatePanel { $0.toggle(now: now) }
        case .lockedTap:
            showUnlock()
        case .seekBy(let side, _, let total):
            guard duration > 0 else { return }
            if series == nil { series = SeekSeries(origin: engine.currentTime) }
            guard var current = series else { return }
            let target = current.apply(side: side, total: total, duration: duration)
            series = current
            nextCard = nil
            userChosePlace()
            engine.seek(to: target, exact: true)
            position = target
            seekBadge = SeekBadge(side: side, text: TimeFormat.series(side: side, total: total, locale: AppLanguage.locale))
            Haptics.light()
        case .seekSeriesEnd:
            if let current = series { offerReturnPoint(from: current.origin, to: current.target) }
            series = nil
            noteAction()
            keepBadge()
            updateNowPlaying()
        case .scrubStart:
            guard duration > 0 else { return }
            let origin = engine.currentTime
            scrub = (origin: origin, target: origin, wasPlaying: engine.isPlaying, cancelled: false)
            nextCard = nil
            engine.pause()
            userChosePlace()
        case .scrubMove(let delta, let cancel):
            guard var state = scrub else { return }
            state.target = clampTime(state.origin + delta, duration: duration)
            if cancel != state.cancelled { Haptics.medium() }
            state.cancelled = cancel
            scrub = state
            // Живой кадр на самом видео. При отмене показываем исходное место.
            let shown = cancel ? state.origin : state.target
            engine.seek(to: shown, exact: false)
            position = shown
            scrubText = cancel ? String(localized: "Отпустите, чтобы отменить")
                : TimeFormat.scrub(delta: state.target - state.origin, target: state.target)
        case .scrubEnd:
            finishScrub(apply: true)
        case .scrubCancel:
            finishScrub(apply: false)
        case .levelStart(let kind):
            levelStartValue = kind == .volume ? userVolume : Double(currentBrightness())
            levelHUD = LevelHUD(kind: kind, value: levelStartValue)
        case .levelMove(let kind, let delta):
            let value = min(1, max(0, levelStartValue + delta))
            if (value == 0 || value == 1) && levelHUD?.value != value { Haptics.light() }
            setLevel(kind, value)
            levelHUD = LevelHUD(kind: kind, value: value)
        case .levelEnd:
            levelHUD = nil
        case .levelCancel(let kind):
            setLevel(kind, levelStartValue)
            levelHUD = nil
        case .holdStart(let speed), .holdSpeed(let speed):
            if holdSpeed == nil { Haptics.medium() } else { Haptics.selection() }
            holdSpeed = speed
            engine.speed = effectiveSpeed
            mutatePanel { $0.hide() }
        case .holdEnd:
            holdSpeed = nil
            engine.speed = effectiveSpeed
            updateNowPlaying()
        case .pinchStart:
            zoom.begin()
        case .pinchMove(let scale, let dx, let dy):
            applyPinch(scale: scale, dx: dx, dy: dy)
        case .pinchEnd:
            zoom.end(fillScale: fillScale)
            rememberZoom()
            if zoom.scale == 1 {
                flash(String(localized: "Вписать"))
            } else if zoom.scale == fillScale {
                flash(String(localized: "Заполнить"))
            } else {
                flash("\(Int((zoom.scale * 100).rounded())) %")
            }
        case .twoFingerTap:
            sayAgain()
        }
    }

    private func finishScrub(apply: Bool) {
        guard let state = scrub else { return }
        scrub = nil
        scrubText = nil
        let target = releaseTarget(apply ? state.target : state.origin, duration: duration,
                                   playing: state.wasPlaying)
        userChosePlace()
        engine.seek(to: target, exact: true)
        position = target
        noteAction()
        if state.wasPlaying { engine.play() }
        if apply { offerReturnPoint(from: state.origin, to: target) }
        updateNowPlaying()
    }

    // MARK: полоса перемотки

    /// `x` и `width` в координатах полосы, `above` это насколько палец выше неё.
    func barDrag(x: Double, above: Double, width: Double) {
        // Видео сменилось под пальцем: прежнее ведение к новому не применяется.
        guard barDragOwner.accepts(video: generation) else { return }
        guard duration > 0, width > 0 else { return }
        if barScrub == nil {
            userTouched()
            let origin = engine.currentTime
            let start = clampTime(x / width * duration, duration: duration)
            barScrub = (scrubber: BarScrubber(position: start, x: x), origin: origin, wasPlaying: engine.isPlaying)
            nextCard = nil
            engine.pause()
            userChosePlace()
            mutatePanel { $0.hold() }
        }
        guard var state = barScrub else { return }
        let target = state.scrubber.move(x: x, heightAboveBar: above, width: width, duration: duration)
        barScrub = state
        engine.seek(to: target, exact: false)
        position = target
        let precision = BarScrubber.precision(heightAboveBar: above)
        scrubText = TimeFormat.clock(target) + (precision == 1 ? "" : precision == 0.5 ? String(localized: " · точность ½") : String(localized: " · точность ¼"))
    }

    /// Палец убран с полосы.
    func barDragEnded() {
        barDragOwner.release()
        endBarScrub()
    }

    /// Парный к barDrag. Безопасно вызывать повторно.
    func endBarScrub() {
        guard let state = barScrub else { return }
        barScrub = nil
        scrubText = nil
        let target = releaseTarget(state.scrubber.position, duration: duration, playing: state.wasPlaying)
        userChosePlace()
        engine.seek(to: target, exact: true)
        position = target
        noteAction()
        if state.wasPlaying { engine.play() }
        offerReturnPoint(from: state.origin, to: target)
        mutatePanel { $0.release(now: now) }
        updateNowPlaying()
    }

    // MARK: яркость и громкость

    private var screen: UIScreen? { Orientation.scene?.screen }

    func currentBrightness() -> CGFloat {
        chosenBrightness ?? screen?.brightness ?? 0.5
    }

    func setLevel(_ kind: LevelKind, _ value: Double) {
        switch kind {
        case .volume:
            userVolume = value
            engine.volume = value
        case .brightness:
            chosenBrightness = CGFloat(value)
            setScreenBrightness(CGFloat(value))
        }
    }

    func setScreenBrightness(_ value: CGFloat) {
        guard let screen else { return }
        if originalBrightness == nil { originalBrightness = screen.brightness }
        screen.brightness = value
    }

    /// Вернуть яркость, какой она была до плеера.
    func restoreBrightness() {
        if let original = originalBrightness { screen?.brightness = original }
        originalBrightness = nil
    }

    // MARK: масштаб

    var fillScale: Double {
        Zoom.fillScale(videoWidth: videoSize.width, videoHeight: videoSize.height,
                       viewWidth: gestures.width, viewHeight: videoHeight)
    }

    private func rememberZoom() {
        let scale = zoom.scale
        let fill = scale > 1 && scale == fillScale
        remember {
            $0.zoomScale = scale
            $0.zoomFill = fill
        }
    }

    /// Масштаб, выбранный щипком в этой папке. Зависит от видео и экрана, поэтому
    /// применяется, когда известны оба, и заново после поворота.
    func applyFolderZoom() {
        guard memoryKey != nil, let scale = folderMemory.zoomScale,
              videoSize.width > 0, videoSize.height > 0, gestures.width > 1 else { return }
        var restored = zoom
        restored.restore(scale: folderMemory.zoomFill == true ? fillScale : scale)
        if restored != zoom { zoom = restored }
    }

    private func applyPinch(scale: Double, dx: Double, dy: Double) {
        let fitted = Zoom.fitted(videoWidth: videoSize.width, videoHeight: videoSize.height,
                                 viewWidth: gestures.width, viewHeight: videoHeight)
        zoom.apply(scale: scale, dx: dx, dy: dy, fittedWidth: fitted.width, fittedHeight: fitted.height,
                   viewWidth: gestures.width, viewHeight: videoHeight)
    }
}
