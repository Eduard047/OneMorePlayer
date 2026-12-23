import CoreGraphics
import Foundation
import Libmpv

/// Отдельные экземпляры mpv для «Карты» и анализа звука: воспроизведению они не мешают.
/// Обе функции блокирующие, вызывать только с фонового потока.
enum MPVOffline {
    /// Встроенные скрипты mpv (LuaJIT) load-scripts=no не отключает: у каждого свой ключ.
    static let noScripts: [(String, String)] = [
        ("load-stats-overlay", "no"), ("load-console", "no"), ("load-auto-profiles", "no"), ("load-select", "no"),
        ("load-positioning", "no"), ("load-commands", "no"), ("load-context-menu", "no"),
    ]

    private static let common = [
        ("config", "no"), ("load-scripts", "no"), ("ytdl", "no"), ("terminal", "no"),
        ("access-references", "no"), ("demuxer-lavf-o", "protocol_whitelist=[file,crypto,data]"),
        ("osc", "no"),
    ] + noScripts

    /// Кадры по ключевым точкам через программный вывод mpv в память.
    /// `each` получает номер кадра, картинку и длину видео; false прекращает работу.
    static func frames(url: URL, count: Int, width: Int = 320, height: Int = 180,
                       first: Int = 0, step: Int = 1, times: [Double]? = nil, each: (Int, CGImage, Double) -> Bool) {
        let restart = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let failed = Flag()
        guard let core = MPVCore(options: common + [
            ("vo", "libmpv"), ("hwdec", "videotoolbox-copy"), ("aid", "no"), ("sid", "no"),
            ("pause", "yes"), ("keep-open", "yes"), ("hr-seek", "no"),
        ], handler: { event in
            if case .restart = event { restart.signal() }
            // Битый файл: не ждать впустую.
            if case .endFile(let error) = event, error != nil { failed.set(); restart.signal() }
        }) else { return }
        var render: OpaquePointer?
        let api = strdup("sw")
        defer { free(api) }
        var params = [mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: api), mpv_render_param()]
        _ = core.withHandle { mpv_render_context_create(&render, $0, &params) }
        defer {
            if let render { mpv_render_context_free(render) }
            core.quit { done.signal() }
        }
        guard let render else { return }
        let stride = width * 4
        var pixels = Data(count: stride * height)
        // Кадры надо забирать и пока ждём: без этого вывод держит паузу, и файл без звука открывается секундами.
        func arrived(_ seconds: Double) -> Bool {
            let end = DispatchTime.now() + seconds
            repeat {
                if restart.wait(timeout: .now() + 0.01) == .success { return true }
                if mpv_render_context_update(render) & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue) != 0 { _ = draw() }
            } while DispatchTime.now() < end
            return false
        }
        func draw() -> Int32 {
            var size: [Int32] = [Int32(width), Int32(height)]
            var rowBytes = stride
            let format = strdup("rgb0")
            defer { free(format) }
            return pixels.withUnsafeMutableBytes { buffer in
                size.withUnsafeMutableBufferPointer { sizePointer in
                    withUnsafeMutablePointer(to: &rowBytes) { stridePointer in
                        var p = [
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: sizePointer.baseAddress),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: format),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: stridePointer),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: buffer.baseAddress),
                            mpv_render_param(),
                        ]
                        return mpv_render_context_render(render, &p)
                    }
                }
            }
        }
        core.command(["loadfile", url.path])
        guard arrived(10), !failed.value, let duration = core.double("duration") else { return }
        for i in Swift.stride(from: first, to: count, by: step) {
            core.command(["seek", String(times?[i] ?? duration * (Double(i) + 0.5) / Double(count)), "absolute+keyframes"])
            guard arrived(5) else { continue }
            _ = mpv_render_context_update(render)
            let result = draw()
            guard result >= 0, let provider = CGDataProvider(data: pixels as CFData),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            else { continue }
            if !each(i, image, duration) { return }
        }
    }

#if DEBUG
    static func frames(url: URL, count: Int, width: Int = 320, height: Int = 180,
                       first: Int = 0, step: Int = 1) -> [CGImage] {
        var images: [CGImage] = []
        frames(url: url, count: count, width: width, height: height, first: first, step: step) { _, image, _ in
            images.append(image)
            return true
        }
        return images
    }
#endif

    /// Точный кадр в размере видео: для «Сохранить кадр».
    static func fullFrame(url: URL, at time: Double) -> CGImage? {
        let loaded = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        guard let core = MPVCore(options: common + [
            ("vo", "null"), ("hwdec", "no"), ("aid", "no"), ("sid", "no"), ("pause", "yes"), ("keep-open", "yes"),
            ("start", String(time)), ("hr-seek", "yes"),
        ], handler: { event in
            if case .restart = event { loaded.signal() }
            if case .endFile(let error) = event, error != nil { loaded.signal() }
        }) else { return nil }
        defer { core.quit { done.signal() } }
        core.command(["loadfile", url.path])
        guard loaded.wait(timeout: .now() + 20) == .success else { return nil }
        return core.screenshot()
    }

    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        func set() { lock.lock(); on = true; lock.unlock() }
        var value: Bool { lock.lock(); defer { lock.unlock() }; return on }
    }

    /// Весь звук в стерео 48 кГц s16 быстрее реального времени, через канал: на диск ничего не пишется.
    /// false, если отменено, звука нет или вышло время.
    static func audio(url: URL, track: Int?, cancel: Flag, timeout: Double = 600,
                      chunk: (UnsafeBufferPointer<Int16>) -> Void) -> Bool {
        let pipe = FileManager.default.temporaryDirectory.appendingPathComponent("om-" + UUID().uuidString).path
        guard mkfifo(pipe, 0o600) == 0 else { return false }
        defer { unlink(pipe) }
        // Свой «писатель» держит канал открытым, пока mpv не вышел: чтение ждёт данных без опроса.
        let input = open(pipe, O_RDONLY | O_NONBLOCK)
        guard input >= 0 else { return false }
        defer { close(input) }
        let keeper = open(pipe, O_WRONLY)
        guard keeper >= 0 else { return false }
        _ = fcntl(input, F_SETFL, 0)
        let ended = Flag(), failed = Flag(), late = Flag()
        guard let core = MPVCore(options: common + [
            ("vid", "no"), ("sid", "no"), ("vo", "null"), ("untimed", "yes"), ("aid", track.map(String.init) ?? "auto"),
            ("ao", "pcm"), ("ao-pcm-file", pipe), ("ao-pcm-waveheader", "no"),
            ("audio-samplerate", String(AudioAnalysis.rate)), ("audio-channels", "stereo"), ("audio-format", "s16"),
        ], handler: { event in
            if case .endFile(let error) = event {
                if error != nil { failed.set() }
                ended.set()
            }
        }) else { close(keeper); return false }
        core.command(["loadfile", url.path])
        // Конец файла, отмену и срок ждёт отдельный поток. Читать надо и после остановки: иначе mpv повиснет на записи.
        Thread.detachNewThread {
            let deadline = DispatchTime.now() + timeout
            while !cancel.value && !ended.value && DispatchTime.now() < deadline { usleep(20_000) }
            if !ended.value && !cancel.value { late.set() }
            core.quit { close(keeper) }
        }
        var buffer = [Int16](repeating: 0, count: 32768)
        var odd = 0, total = 0
        while true {
            let n = buffer.withUnsafeMutableBytes { read(input, $0.baseAddress! + odd, $0.count - odd) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { break }
            let bytes = odd + n, whole = bytes / 2
            if !cancel.value { buffer.withUnsafeBufferPointer { chunk(UnsafeBufferPointer(rebasing: $0[0..<whole])) } }
            total += whole
            odd = bytes % 2
            if odd == 1 { buffer.withUnsafeMutableBytes { $0[0] = $0[whole * 2] } }
        }
        return !late.value && !cancel.value && !failed.value && total > 0
    }
}
