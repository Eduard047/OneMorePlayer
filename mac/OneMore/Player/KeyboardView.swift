import SwiftUI

/// Клавиша, как на крышке: одна и та же в клавиатуре обучения и в справке.
struct KeyCap: View {
    let text: String
    var sub: String? = nil
    var width: CGFloat? = nil
    var height: CGFloat = 24
    var font: CGFloat = 13
    var lit = false

    var body: some View {
        Text(text)
            .font(.system(size: font, weight: .medium, design: .rounded))
            .foregroundColor(lit ? .black : .white.opacity(0.85))
            .lineLimit(1)
            .padding(.horizontal, width == nil ? 7 : 0)
            .frame(minWidth: width == nil ? height : nil)
            .frame(width: width, height: height)
            .background(RoundedRectangle(cornerRadius: min(5, height * 0.25)).fill(lit ? Theme.accent : Color.white.opacity(0.13)))
            .overlay(RoundedRectangle(cornerRadius: min(5, height * 0.25)).stroke(Color.white.opacity(lit ? 0 : 0.18), lineWidth: 0.5))
            .shadow(color: lit ? Theme.accent.opacity(0.9) : .clear, radius: lit ? 5 : 0)
            .overlay(alignment: .bottomTrailing) {
                if let sub {
                    Text(sub).font(.system(size: font * 0.7)).foregroundColor(lit ? .black.opacity(0.7) : .white.opacity(0.5))
                        .padding(.trailing, 2).padding(.bottom, 1)
                }
            }
    }
}

/// Клавиатура ноутбука Apple: подсвечена клавиша с нужным keyCode.
struct KeyboardView: View {
    let highlighted: UInt16?
    var width: CGFloat = 356

    private struct Key {
        let code: Int
        let label: String
        var units: CGFloat = 1
    }

    private static let rows: [[Key]] = [
        [.init(code: 53, label: "esc", units: 1.5)] + (1...12).map { Key(code: -1, label: "F\($0)") } + [.init(code: -1, label: "")],
        row([50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24], "` 1 2 3 4 5 6 7 8 9 0 - =") + [.init(code: 51, label: "⌫", units: 1.5)],
        [.init(code: 48, label: "⇥", units: 1.5)] + row([12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 42], "Q W E R T Y U I O P [ ] \\"),
        [.init(code: 57, label: "⇪", units: 1.75)] + row([0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39], "A S D F G H J K L ; '") + [.init(code: 36, label: "↩", units: 1.75)],
        [.init(code: 56, label: "⇧", units: 2.25)] + row([6, 7, 8, 9, 11, 45, 46, 43, 47, 44], "Z X C V B N M , . /") + [.init(code: 60, label: "⇧", units: 2.25)],
    ]

    private static func row(_ codes: [Int], _ labels: String) -> [Key] {
        zip(codes, labels.split(separator: " ")).map { Key(code: $0, label: String($1)) }
    }

    /// На русской и украинской раскладке на тех же клавишах другие буквы: подписываем их мелко.
    private static let cyrillic: [Int: String] = [15: "К", 3: "А", 40: "Л", 46: "Ь", 1: "Ы", 0: "Ф"]
    private var showsCyrillic: Bool { ["ru", "uk"].contains(Bundle.main.preferredLocalizations.first ?? "") }

    var body: some View {
        // Ряд это 14,5 ширины обычной клавиши.
        let gap: CGFloat = 3
        let unit = (width - gap * 13) / 14.5
        VStack(alignment: .leading, spacing: gap) {
            ForEach(Self.rows.indices, id: \.self) { r in
                let keys = Self.rows[r]
                // Зазоров в ряду разное число: ширину единицы считаем на ряд, края выходят ровными.
                let u = (width - gap * CGFloat(keys.count - 1)) / keys.reduce(0) { $0 + $1.units }
                HStack(spacing: gap) {
                    ForEach(keys.indices, id: \.self) { i in cap(keys[i], width: keys[i].units * u, height: r == 0 ? unit * 0.6 : unit) }
                }
            }
            bottomRow(unit: unit, gap: gap)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.55)))
    }

    private func cap(_ key: Key, width: CGFloat, height: CGFloat) -> some View {
        KeyCap(text: key.label, sub: showsCyrillic ? Self.cyrillic[key.code] : nil, width: width, height: height,
               font: max(7, height * (key.code == -1 || key.label.count > 1 ? 0.36 : 0.45)),
               lit: highlighted.map { Int($0) == key.code } ?? false)
    }

    /// Нижний ряд: модификаторы, пробел и стрелки перевёрнутой буквой Т.
    private func bottomRow(unit: CGFloat, gap: CGFloat) -> some View {
        let left = ["fn", "⌃", "⌥", "⌘"], right = ["⌘", "⌥"]
        let widths: [CGFloat] = [1, 1, 1, 1.25, 5, 1.25, 1, 1, 1, 1]
        let u = (width - gap * CGFloat(widths.count - 1)) / widths.reduce(0, +)
        let half = (unit - gap) / 2
        return HStack(alignment: .bottom, spacing: gap) {
            ForEach(0..<4, id: \.self) { i in KeyCap(text: left[i], width: widths[i] * u, height: unit, font: unit * 0.4) }
            KeyCap(text: "", width: 5 * u, height: unit, lit: highlighted == 49)
            ForEach(0..<2, id: \.self) { i in KeyCap(text: right[i], width: widths[5 + i] * u, height: unit, font: unit * 0.4) }
            arrow("←", 123, width: u, height: half)
            VStack(spacing: gap) {
                arrow("↑", 126, width: u, height: half)
                arrow("↓", 125, width: u, height: half)
            }
            arrow("→", 124, width: u, height: half)
        }
    }

    private func arrow(_ text: String, _ code: UInt16, width: CGFloat, height: CGFloat) -> some View {
        KeyCap(text: text, width: width, height: height, font: max(7, height * 0.7), lit: highlighted == code)
    }
}
