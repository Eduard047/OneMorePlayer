import SwiftUI
import PlayerCore

/// «Поиск по репликам»: весь текст субтитров из файла, касание ведёт к реплике.
@MainActor
struct LineSearchSheet: View {
    @ObservedObject var model: PlayerModel
    @State private var query = ""

    var body: some View {
        NavigationStack {
            let timeline = model.timeline ?? SubtitleTimeline(cues: [])
            let found = timeline.search(query)
            let current = timeline.lastIndex(startingBefore: model.position)
            ScrollViewReader { proxy in
                List(found, id: \.self) { index in
                    Button {
                        model.userTouched()
                        model.sheet = nil
                        model.userSeek(to: timeline.start(of: index))
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(TimeFormat.clock(timeline.start(of: index)))
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                            Text(timeline.cues[index].text)
                                .foregroundColor(index == current ? Theme.accent : .primary)
                        }
                    }
                    .id(index)
                }
                .onAppear {
                    if let current { proxy.scrollTo(current, anchor: .center) }
                }
                .overlay {
                    if found.isEmpty { Text("Ничего не нашлось").foregroundColor(.secondary) }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Слово из реплики")
            .navigationTitle("Реплики")
            .navigationBarTitleDisplayMode(.inline)
            .keepsNavigationBar()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { model.sheet = nil }
                }
            }
        }
    }
}
