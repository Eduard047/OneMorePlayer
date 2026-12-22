import Foundation

/// Масштаб картинки щипком: вписать, заполнить, свободно до 4×.
public struct Zoom: Equatable, Sendable {
    public static let maximum = 4.0

    public private(set) var scale = 1.0
    public private(set) var offsetX = 0.0
    public private(set) var offsetY = 0.0
    private var startScale = 1.0
    private var startX = 0.0
    private var startY = 0.0

    public init() {}

    /// Размер картинки, вписанной в экран.
    public static func fitted(videoWidth: Double, videoHeight: Double,
                              viewWidth: Double, viewHeight: Double) -> (width: Double, height: Double) {
        guard videoWidth > 0, videoHeight > 0, viewWidth > 0, viewHeight > 0 else {
            return (viewWidth, viewHeight)
        }
        let k = min(viewWidth / videoWidth, viewHeight / videoHeight)
        return (videoWidth * k, videoHeight * k)
    }

    /// Во сколько раз увеличить вписанную картинку, чтобы не осталось полос.
    public static func fillScale(videoWidth: Double, videoHeight: Double,
                                 viewWidth: Double, viewHeight: Double) -> Double {
        let f = fitted(videoWidth: videoWidth, videoHeight: videoHeight, viewWidth: viewWidth, viewHeight: viewHeight)
        guard f.width > 0, f.height > 0 else { return 1 }
        return min(maximum, max(viewWidth / f.width, viewHeight / f.height))
    }

    public mutating func begin() {
        startScale = scale
        startX = offsetX
        startY = offsetY
    }

    public mutating func apply(scale factor: Double, dx: Double, dy: Double,
                               fittedWidth: Double, fittedHeight: Double,
                               viewWidth: Double, viewHeight: Double) {
        scale = min(Self.maximum, max(1, startScale * factor))
        let maxX = max(0, (fittedWidth * scale - viewWidth) / 2)
        let maxY = max(0, (fittedHeight * scale - viewHeight) / 2)
        offsetX = min(maxX, max(-maxX, startX + dx))
        offsetY = min(maxY, max(-maxY, startY + dy))
    }

    /// Прилипание к «вписать» и «заполнить».
    public mutating func end(fillScale: Double) {
        if abs(scale - 1) < 0.08 {
            reset()
        } else if abs(scale - fillScale) < 0.08 {
            scale = fillScale
            offsetX = 0
            offsetY = 0
        }
    }

    /// Запомненный для папки масштаб.
    public mutating func restore(scale value: Double) {
        reset()
        scale = value.isFinite ? min(Self.maximum, max(1, value)) : 1
    }

    public mutating func reset() {
        scale = 1
        offsetX = 0
        offsetY = 0
    }
}
