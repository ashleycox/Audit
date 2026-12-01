import SwiftUI

struct UndoHistorySidebar: View {
    @Bindable var model: UndoHistoryBrowserModel
    @FocusState private var focus: Focus?
    private enum Focus { case edits }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Edits").font(.headline).accessibilityAddTraits(.isHeader)
                TextField("Search Edits", text: $model.search)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("history.search")
            }
            .padding(16)

            let currentIndex = model.history.entries.firstIndex { $0.id == model.history.currentID }
            let indices = Dictionary(uniqueKeysWithValues: model.history.entries.enumerated().map { ($1.id, $0) })
            ScrollViewReader { proxy in
                List(model.visibleEntries, selection: $model.selectedID) { entry in
                    let state = model.stateLabel(at: indices[entry.id] ?? 0, currentIndex: currentIndex)
                    UndoHistoryRow(entry: entry, state: state, isSaved: entry.id == model.history.savedID)
                        .tag(entry.id)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Edits")
                .accessibilityIdentifier("history.edits")
                .focused($focus, equals: .edits)
                .overlay {
                    if model.visibleEntries.isEmpty {
                        Text(model.search.isEmpty ? "No edits yet." : "No matching edits.")
                            .foregroundStyle(.secondary)
                            .padding(16)
                    }
                }
                .onAppear { scrollToSelection(proxy) }
                .onChange(of: model.scrollRequest) {
                    focus = .edits
                    scrollToSelection(proxy)
                }
            }

            Divider()
            Button("Show Current", systemImage: "scope", action: model.showCurrent)
                .disabled(!model.canShowCurrent)
                .accessibilityIdentifier("history.showCurrent")
                .padding(16)
        }
        .defaultFocus($focus, .edits)
    }

    // Scroll to the stable entry ID when the model chooses a row, including after a command
    // to jump to the current state.
    private func scrollToSelection(_ proxy: ScrollViewProxy) {
        if let selected = model.selectedID { proxy.scrollTo(selected) }
    }
}
