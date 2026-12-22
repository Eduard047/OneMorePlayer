import AVFoundation

enum AudioSessionControl {
    /// `setActive` ждёт звуковую систему и на главном потоке подвешивает экран.
    /// Очередь последовательная: включение и выключение не меняются местами.
    private static let queue = DispatchQueue(label: "app.onemore.player.audio-session", qos: .userInitiated)

    static func activate() {
        // Категория нужна до первого `play`, поэтому сразу; это быстро.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        queue.async { try? AVAudioSession.sharedInstance().setActive(true) }
    }

    static func deactivate() {
        queue.async { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
}
