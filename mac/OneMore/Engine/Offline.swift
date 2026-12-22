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
    static func frames(url: URL, count: Int, width: Int = 320, height: Int = 180,
                       first: Int = 0, step: Int = 1) -> [CGImage] {
        let restart = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        guard let core = MPVCore(options: common + [
            ("vo", "libmpv"), ("hwdec", "videotoolbox-copy"), ("aid", "no"), ("sid", "no"),
            ("pause", "yes"), ("keep-open", "yes"), ("hr-seek", "no"),
        ], handler: { event in
            if case .restart = event { restart.signal() }
        }) else { return [] }
        var render: OpaquePointer?
        let api = strdup("sw")
        defer { free(api) }
        var params = [mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: api), mpv_render_param()]
        _ = core.withHandle { mpv_render_context_create(&render, $0, &params) }
        var images: [CGImage] = []
        defer {
            if let render { mpv_render_context_free(render) }
            core.quit { done.signal() }
        }
        guard let render else { return [] }
        core.command(["loadfile", url.path])
        guard restart.wait(timeout: .now() + 10) == .success, let duration = core.double("duration") else { return [] }
        let stride = width * 4
        var pixels = Data(count: stride * height)
        for i in Swift.stride(from: first, to: count, by: step) {
            core.command(["seek", String(duration * (Double(i) + 0.5) / Double(count)), "absolute+keyframes"])
            guard restart.wait(timeout: .now() + 5) == .success else { continue }
            _ = mpv_render_context_update(render)
            var size: [Int32] = [Int32(width), Int32(height)]
            var rowBytes = stride
            let format = strdup("rgb0")
            defer { free(format) }
            let result = pixels.withUnsafeMutableBytes { buffer in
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
            guard result >= 0, let provider = CGDataProvider(data: pixels as CFData),
                  let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            else { continue }
            images.append(image)
        }
        return images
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
