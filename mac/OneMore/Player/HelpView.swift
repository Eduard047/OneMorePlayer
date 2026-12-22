import SwiftUI

/// Все клавиши по группам. Строится только из KeyMap.
struct HelpView: View {
    @ObservedObject var model: PlayerModel

    struct Row: Identifiable {
        let id: String
        let name: String
        var keys: [[String]]
    }

    static func rows(_ group: KeyGroup) -> [Row] {
        var rows: [Row] = []
        for b in KeyMap.bindings where b.ready && b.group == group {
            if b.digit != nil {
                if b.digit == 0 { rows.append(Row(id: "jump", name: L("help.jump"), keys: [["0 – 9"]])) }
                continue
            }
            // Две клавиши одного действия стоят в одной строке.
            if let i = rows.firstIndex(where: { $0.id == b.nameKey }) { rows[i].keys.append(caps(b)); continue }
            rows.append(Row(id: b.nameKey, name: b.name, keys: [caps(b)]))
        }
        return rows
    }

    private static func caps(_ b: KeyBinding) -> [String] {
        if b.keyCode == 49 { return [L("tutorial.space")] }
        var rest = b.label[...], keys: [String] = []
        while let first = rest.first, "⌘⇧⌥⌃".contains(first) { keys.append(String(first)); rest = rest.dropFirst() }
        return keys + [String(rest)]
    }

    var body: some View {
        ZStack {
            // Кнопка, а не жест: щелчок мимо карточки должен срабатывать всегда.
            Button { model.helpShown = false } label: { Color.black.opacity(0.6).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            GeometryReader { geometry in
                panel(maxHeight: geometry.size.height - 24)
                    .frame(width: min(660, geometry.size.width - 24))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func panel(maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("key.help")).font(.title3.bold())
                Spacer()
                Button { model.helpShown = false } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain).foregroundColor(.white.opacity(0.6))
                    .help("\(L("panel.close")) (Esc)")
                    .accessibilityLabel(L("panel.close"))
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            ViewThatFits(in: .vertical) {
                columns
                // Низ растворяется: видно, что список листается, а не обрезан.
                ScrollView { columns.padding(.bottom, 24) }
                    .mask(VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
                    })
            }
            Button(L("help.tutorial")) { model.startTutorial() }
                .buttonStyle(AccentButton())
                .padding(.vertical, 8)
        }
        // Фон раньше предела высоты: карточка по содержимому, без пустых полей сверху и снизу.
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.09).opacity(0.97)))
        .contentShape(Rectangle())
        .onTapGesture {}
        .frame(maxHeight: maxHeight)
    }

    private var columns: some View {
        HStack(alignment: .top, spacing: 28) {
            column([.playback, .sound, .help])
            column([.seek, .view, .file])
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 4)
    }

    private func column(_ groups: [KeyGroup]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(groups, id: \.self) { group in
                VStack(alignment: .leading, spacing: 2) {
                    Text(L(group == .file ? "menu.file" : "menu.\(group.rawValue)"))
                        .font(.subheadline.bold()).foregroundColor(Theme.accent)
                    ForEach(Self.rows(group)) { row in
                        HStack(spacing: 8) {
                            Text(row.name).font(.callout).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            HStack(spacing: 8) {
                                ForEach(row.keys.indices, id: \.self) { i in
                                    HStack(spacing: 2) {
                                        ForEach(row.keys[i], id: \.self) { KeyCap(text: $0, height: 21, font: 12) }
                                    }
                                }
                            }
                            .fixedSize()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}
