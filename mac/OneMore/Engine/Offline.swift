import CoreGraphics
import Foundation
import Libmpv

/// Отдельные экземпляры mpv для «Карты» и анализа звука: воспроизведению они не мешают.
/// Обе функции блокирующие, вызывать только с фонового потока.
enum Offline {
    private static let common = [
        ("config", "no"), ("load-scripts", "no"), ("ytdl", "no"), ("terminal", "no"),
        ("access-references", "no"), ("demuxer-lavf-o", "protocol_whitelist=[file,crypto,data]"),
    ]

    /// Кадры по ключевым точкам через программный вывод mpv в память.
    /// `each` получает номер кадра, картинку и длину видео; false прекращает работу.
    static func frames(url: URL, count: Int, width: Int = 320, height: Int = 180,
                       first: Int = 0, step: Int = 1, each: (Int, CGImage, Double) -> Bool) {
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
            core.command(["seek", String(duration * (Double(i) + 0.5) / Double(count)), "absolute+keyframes"])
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

    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        func set() { lock.lock(); on = true; lock.unlock() }
        var value: Bool { lock.lock(); defer { lock.unlock() }; return on }
    }

    /// Весь звук в моно 8 кГц s16 быстрее реального времени: сырьё для пропуска тишины.
    static func dumpAudio(url: URL, to output: URL, timeout: Double = 300) -> Bool {
        let ended = DispatchSemaphore(value: 0)
        var failed = false
        guard let core = MPVCore(options: common + [
            ("vid", "no"), ("sid", "no"), ("vo", "null"), ("untimed", "yes"),
            ("ao", "pcm"), ("ao-pcm-file", output.path), ("ao-pcm-waveheader", "no"),
            ("audio-samplerate", "8000"), ("audio-channels", "mono"), ("audio-format", "s16"),
        ], handler: { event in
            if case .endFile(let error) = event { failed = error != nil; ended.signal() }
        }) else { return false }
        core.command(["loadfile", url.path])
        let inTime = ended.wait(timeout: .now() + timeout) == .success
        let done = DispatchSemaphore(value: 0)
        core.quit { done.signal() }
        _ = done.wait(timeout: .now() + 10)
        return inTime && !failed
    }
}
