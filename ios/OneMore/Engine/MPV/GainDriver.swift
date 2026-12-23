import Foundation

/// 50 раз в секунду ставит mpv «volume-gain» по месту звука: ночной звук и затухание таймера сна.
/// Громкость пользователя и «без звука» остаются своими свойствами mpv.
final class GainDriver: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.onemore.gain", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var core: MPVCore?
    private var curve: GainCurve?
    private var fadeDb = 0.0
    private var userDb = 0.0
    private var last = 0.0
#if DEBUG
    private var trace: [(clock: Double, position: Double, db: Double)] = []
    var samples: [(clock: Double, position: Double, db: Double)] { queue.sync { trace } }
    func clearTrace() { queue.sync { trace = [] } }
#endif

    /// Всё нулевое: таймер не нужен, усиление возвращается к 0 дБ.
    func set(core: MPVCore?, curve: GainCurve?, fade: Double, volume: Double) {
        queue.async { [self] in
            // Прежнему движку усиление возвращается до того, как его отключить: иначе следующее видео звучит с чужим.
            if core !== self.core { apply(0) }
            self.core = core
            self.curve = curve
            fadeDb = fade >= 1 ? 0 : max(-96, 20 * log10(max(fade, 1e-5)))
            // Громкость mpv кубическая.
            userDb = 60 * log10(max(volume, 0.01))
            if curve == nil && fadeDb == 0 {
                timer?.cancel()
                timer = nil
                apply(0)
                return
            }
            tick()
            guard timer == nil else { return }
            let new = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            new.schedule(deadline: .now() + 0.02, repeating: 0.02, leeway: .milliseconds(1))
            new.setEventHandler { [weak self] in self?.tick() }
            new.resume()
            timer = new
        }
    }

    /// Сразу после перемотки, не дожидаясь, пока mpv назовёт новое место.
    func jump(to time: Double) {
        queue.async { [self] in
            if let curve { apply(curve.db(at: time, userDb: userDb) + fadeDb) }
        }
    }

    func stop() { set(core: nil, curve: nil, fade: 1, volume: 1) }

    private func tick() {
        guard let core else { return }
        var db = fadeDb
        if let curve {
            guard let position = core.double("audio-pts") ?? core.double("time-pos") else { return }
            db += curve.db(at: position, userDb: userDb)
#if DEBUG
            if trace.count < 3000 { trace.append((ProcessInfo.processInfo.systemUptime, position, db)) }
#endif
        }
        apply(db)
    }

    private func apply(_ db: Double) {
        let db = min(max(db, -96), 12)
        guard abs(db - last) > 0.05 || (db == 0 && last != 0) else { return }
        last = db
        core?.set("volume-gain", String(format: "%.2f", db))
    }
}
