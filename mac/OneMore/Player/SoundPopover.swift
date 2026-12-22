import SwiftUI

/// «Звук и субтитры»: дорожки, файл субтитров, сдвиг и размер.
struct SoundPopover: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header(L("panel.audio"))
            if model.tracks.audio.isEmpty { Text("—").foregroundColor(.secondary).padding(.leading, 22) }
            ForEach(model.tracks.audio) { track in
                row(track.name, selected: model.tracks.selectedAudio == track.id) { model.selectAudio(track.id) }
            }
            Divider().padding(.vertical, 4)
            header(L("panel.subtitles"))
            row(L("panel.off"), selected: model.tracks.selectedSubtitle == nil) { model.selectSubtitle(nil) }
            ForEach(model.tracks.subtitles) { track in
                row(track.name, selected: model.tracks.selectedSubtitle == track.id) { model.selectSubtitle(track.id) }
            }
            Button(L("panel.openSubtitles")) { model.onOpenSubtitles?() }
                .buttonStyle(.plain).foregroundColor(Theme.accent)
                .padding(.leading, 22).padding(.vertical, 3)
            Divider().padding(.vertical, 4)
            stepper(L("panel.shift"), value: L("panel.shiftValue", model.subtitleShift),
                    less: { model.shiftSubtitles(-0.1) }, more: { model.shiftSubtitles(0.1) })
            stepper(L("panel.size"), value: "\(Int((model.subtitleScale * 100).rounded())) %",
                    less: { model.scaleSubtitles(-0.1) }, more: { model.scaleSubtitles(0.1) })
        }
        .padding(12)
        .frame(width: 270)
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.subheadline.bold()).foregroundColor(.secondary)
    }

    private func row(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.caption.bold()).foregroundColor(Theme.accent)
                    .opacity(selected ? 1 : 0).frame(width: 16)
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer()
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func stepper(_ title: String, value: String, less: @escaping () -> Void, more: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(title).padding(.leading, 22)
            Spacer()
            Button(action: less) { Image(systemName: "minus").frame(width: 14, height: 14) }.accessibilityLabel("\(title) −")
            Text(value).monospacedDigit().frame(width: 58)
            Button(action: more) { Image(systemName: "plus").frame(width: 14, height: 14) }.accessibilityLabel("\(title) +")
        }
    }
}
