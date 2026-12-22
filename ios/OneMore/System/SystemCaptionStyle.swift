import MediaAccessibility
import SwiftUI

/// Вид субтитров из «Настройки → Универсальный доступ → Субтитры».
struct SystemCaptionStyle {
    var relativeSize: CGFloat
    var textColor: Color
    var background: Color

    static func current() -> SystemCaptionStyle {
        let size = MACaptionAppearanceGetRelativeCharacterSize(.user, nil)
        let text = MACaptionAppearanceCopyForegroundColor(.user, nil).takeRetainedValue()
        let back = MACaptionAppearanceCopyBackgroundColor(.user, nil).takeRetainedValue()
        let opacity = MACaptionAppearanceGetBackgroundOpacity(.user, nil)
        return SystemCaptionStyle(relativeSize: size > 0 ? size : 1,
                                  textColor: Color(uiColor: UIColor(cgColor: text)),
                                  background: Color(uiColor: UIColor(cgColor: back)).opacity(Double(opacity)))
    }
}
