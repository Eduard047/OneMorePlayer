import AppKit
import QuartzCore

/// MoltenVK иногда сбрасывает drawableSize в 1x1, из-за этого картинка мигает (mpv PR 13651).
final class VideoLayer: CAMetalLayer {
    /// Сколько кадров взято на отрисовку: по нему видно, что картинка обновляется.
    let drawn = Counter()

    override var drawableSize: CGSize {
        get { super.drawableSize }
        set { if newValue.width > 1, newValue.height > 1 { super.drawableSize = newValue } }
    }

    /// Размер последней картинки, в которую рисовал mpv.
    private(set) var textureSize = CGSize.zero

    override func nextDrawable() -> CAMetalDrawable? {
        drawn.add(1)
        let drawable = super.nextDrawable()
        if let t = drawable?.texture { textureSize = CGSize(width: t.width, height: t.height) }
        return drawable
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

/// NSView, в слой которого mpv рисует сам (wid + gpu-next + MoltenVK).
final class VideoView: NSView {
    let videoLayer = VideoLayer()
    var onResize: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        videoLayer.backgroundColor = NSColor.black.cgColor
        videoLayer.framebufferOnly = true
        layer = videoLayer
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func layout() { super.layout(); resizeDrawable() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resizeDrawable() }

    private func resizeDrawable() {
        let scale = window?.backingScaleFactor ?? 2
        videoLayer.contentsScale = scale
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        guard size != videoLayer.drawableSize else { return }
        videoLayer.drawableSize = size
        onResize?()
    }
}
