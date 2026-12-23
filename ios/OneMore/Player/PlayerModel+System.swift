import AVFoundation
import UIKit
import PlayerCore

extension PlayerModel: RemoteCommandHandling {
    func observeSystem() {
        let center = NotificationCenter.default
        // Очередь главная, поэтому обработчик выполняется сразу: сохранить позицию надо
        // до того, как система усыпит или закроет приложение.
        func on(_ name: Notification.Name, _ action: @escaping @MainActor @Sendable (PlayerModel) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self { action(self) }
                }
            })
        }
        on(UIApplication.didEnterBackgroundNotification) { $0.enteredBackground() }
        on(UIApplication.willEnterForegroundNotification) { $0.enteringForeground() }
        on(UIApplication.willResignActiveNotification) { $0.cancelGestures(); $0.endBarScrub() }
        on(UIApplication.willTerminateNotification) { $0.save(); $0.restoreBrightness() }
        on(UIAccessibility.voiceOverStatusDidChangeNotification) { $0.updateAssistive() }
        on(UIAccessibility.switchControlStatusDidChangeNotification) { $0.updateAssistive() }

        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = AVAudioSession.InterruptionOptions(
                rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in
                self?.interrupted(began: type == .began, mayResume: options.contains(.shouldResume))
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            // Выдернули наушники: пауза.
            if reason == .oldDeviceUnavailable {
                Task { @MainActor in
                    self?.cutOff()
                    self?.pauseForSystem()
                }
            }
        })
        updateAssistive()
    }

    private func updateAssistive() {
        let on = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        mutatePanel { $0.setAssistive(on, now: now) }
    }

    /// Пауза не по кнопке: наушники, звонок, закрытое окно «картинка в картинке».
    private func pauseForSystem() {
        pauseRequested = true
        stopCountdown()
        engine.pause()
    }

    /// Звонок или выдернутые наушники обрывают фразу: потом вернуться на несколько секунд.
    private func cutOff() {
        guard duration > 0 else { return }
        rewind.paused(position: engine.currentTime, now: wallClock(), byOutside: true)
    }

    private func interrupted(began: Bool, mayResume: Bool) {
        if began {
            // Система могла поставить на паузу раньше, чем пришло уведомление.
            resumeAfterInterruption = isPlaying || now - pausedAt < 1 || (isLoading && !pauseRequested)
            cutOff()
            pauseForSystem()
        } else if mayResume && resumeAfterInterruption && mayPlayNow {
            resumeAfterInterruption = false
            pauseRequested = false
            AudioSessionControl.activate()
            engine.play()
        }
    }

    private func enteredBackground() {
        inBackground = true
        cancelGestures()
        endBarScrub()
        save()
        restoreBrightness()
        if nextCard?.secondsLeft != nil {
            switch HiddenRules.countdownOnLeaving(backgroundAllowed: settings.background) {
            case .stop: stopCountdown()
            case .playNext: playNext(automatic: true)
            case .keep: break
            }
        }
        Task {
            // «Картинка в картинке» может включаться в этот же момент.
            // У mpv этого нет: картинку отсоединяем сразу, рисовать в фоне нельзя.
            if engine.pictureInPictureLayer != nil { try? await Task.sleep(nanoseconds: 500_000_000) }
            guard inBackground, !pip.isActive else { return }
            if settings.background {
                engine.setVideoAttached(false)
            } else {
                engine.pause()
            }
        }
    }

    private func enteringForeground() {
        inBackground = false
        engine.setVideoAttached(true)
        if let chosenBrightness { setScreenBrightness(chosenBrightness) }
        captionStyle = SystemCaptionStyle.current()
    }

    func pictureInPictureStopped() {
        if inBackground && !settings.background { pauseForSystem() }
    }

    func updateNowPlaying() {
        guard duration > 0 else { return }
        nowPlaying.update(title: item.name, duration: duration, position: engine.currentTime,
                          rate: isPlaying ? effectiveSpeed : 0,
                          hasNext: queue.next != nil, hasPrevious: queue.previous != nil)
    }

    // MARK: команды гарнитуры и экрана блокировки

    func remotePlay() {
        userTouched()
        // Приложение не на экране, а фон выключен: невидимого звука не будет.
        guard mayPlayNow else { return }
        pauseRequested = false
        nextCard = nil
        engine.play()
    }

    func remotePause() {
        userTouched()
        pauseForSystem()
    }

    func remoteToggle() {
        if engine.isPlaying || mayPlayNow {
            togglePlay()
        } else {
            userTouched()
        }
    }

    func remoteSkip(_ seconds: Double) {
        userTouched()
        userSeek(to: engine.currentTime + seconds, offerReturn: false)
    }

    func remoteSeek(to seconds: Double) {
        userTouched()
        userSeek(to: seconds)
    }

    func remoteNext() {
        userTouched()
        playNext(automatic: false)
    }

    func remotePrevious() {
        userTouched()
        playPrevious()
    }
}
