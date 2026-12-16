import SwiftUI

struct ClipboardSlotsView: View {
    @State var model: ClipboardSlots
    let close: @MainActor () -> Void
    @FocusState private var listFocused: Bool
    @AccessibilityFocusState private var focusedSlot: Int?
    @State private var order = AudioListOrder.slot
    @State private var query = ""
    @State private var confirmation: Change?
    private enum Change: String, Identifiable {
        case replace, clear
        var id: Self { self }
    }

    var body: some View {
        let rows = model.rows(matching: query, order: order)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Audio Clipboards").font(.title2.bold())
                Spacer()
                if let slot = AudioClipboard.shared.reference.activeSlot {
                    Text("Active " + slot.slotSummary).font(.callout).lineLimit(1).truncationMode(.middle)
                }
            }
            HStack {
                TextField("Search Clipboards", text: $query).shortcutField("clipboards.search")
                    .onSubmit { if !rows.isEmpty { listFocused = true; focusedSlot = model.selected } }
                if !rows.isEmpty {
                    ClearListFilter(identifier: "clipboards.clearSearch") { query = ""; listFocused = true }
                        .disabled(query.isEmpty)
                }
                AudioListOrder.picker($order, choices: [.slot, .name, .duration, .reverse], identifier: "clipboards.sort")
            }.disabled(model.working)
            HStack(alignment: .top, spacing: 18) {
                List(rows, id: \.self, selection: $model.selected) { id in
                    slot(id)
                }
                .listStyle(.bordered)
                .overlay {
                    if rows.isEmpty {
                        EmptySearchResults(message: "No matching clipboards.", identifier: "clipboards.clearSearch",
                                           scope: EditingSheetShortcuts.clipboards) {
                            query = ""
                            listFocused = true
                            focusedSlot = model.selected
                        }
                    }
                }
                .accessibilityLabel("Saved clipboards")
                .shortcutField("clipboards.slots")
                .frame(minWidth: 260, idealWidth: 290, minHeight: 340)
                .focused($listFocused)
                .disabled(model.working)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Clipboard name").font(.headline)
                    TextField("Name", text: $model.name, prompt: Text("Clipboard name"))
                        .shortcutField("clipboards.name")
                    HStack {
                        Button("Rename", action: model.rename).accessibilityIdentifier("clipboards.rename")
                            .disabled(model.item == nil || model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                      model.name == model.item?.name)
                        Button("Clear…") { confirmation = .clear }.accessibilityIdentifier("clipboards.clear").disabled(model.item == nil && !model.damaged)
                    }
                    Divider()
                    Button("Store Current Clipboard", systemImage: "square.and.arrow.down") {
                        if model.item == nil { model.store() } else { confirmation = .replace }
                    }.accessibilityIdentifier("clipboards.store").disabled(!model.canStore)
                    Text("Copy audio in any document, then store it here. Saved clipboards stay on this Mac until cleared.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    HStack {
                        Button(model.playing ? "Stop" : "Play", systemImage: model.playing ? "stop.fill" : "play.fill") {
                            if model.playing { model.stop() } else { model.use(.play, close: close) }
                        }
                        .accessibilityIdentifier("clipboards.play")
                        .disabled(!model.canUse(.play))
                        Toggle("Loop", isOn: $model.loop).accessibilityIdentifier("clipboards.loop").disabled(model.playing)
                        Button(model.revealed == nil ? "Reveal" : "Hide") {
                            if model.revealed == nil { model.use(.reveal, close: close) }
                            else { model.revealed = nil }
                        }.accessibilityIdentifier("clipboards.reveal").disabled(!model.canUse(.reveal))
                    }
                    if let audio = model.revealed {
                        SelectionEndWaveform(source: .clip(audio, channels: Array(0..<audio.channelCount)), context: 0..<audio.frameCount,
                                             selection: 0..<audio.frameCount, boundary: 0, start: true).frame(height: 86)
                    }
                    HStack {
                        use("Paste", .paste)
                        use("Mix", .mix)
                    }
                    if case .waveform = model.target {
                        HStack { use("Replace Selection", .replace); use("Overwrite", .overwrite) }
                    } else {
                        Text("Paste inserts clips at the playhead. Mix adds the sound to a new track.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(width: 275, alignment: .leading).disabled(model.working)
            }
            if let issue = model.issue { Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if model.working { ProgressView().controlSize(.small).accessibilityLabel("Preparing audio") }
                Spacer()
                Button("Cancel", action: close).accessibilityIdentifier("clipboards.cancel").keyboardShortcut(.cancelAction)
                use("Recall", .recall).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(minWidth: 620, idealWidth: 640)
        .task {
            if !model.loaded { await model.refresh() }
            listFocused = true
        }
        .onChange(of: rows) { _, values in
            if let selected = model.selected, values.contains(selected) { return }
            model.selected = values.first
        }
        .onChange(of: focusedSlot) { _, value in
            if let value, rows.contains(value) { model.selected = value }
        }
        .onDisappear(perform: model.close)
        .alert(item: $confirmation) { action in
            let name = model.item?.name ?? "clipboard"
            let replace = action == .replace
            return Alert(title: Text((replace ? "Replace " : "Clear ") + name + "?"),
                         message: Text("The audio currently stored in this slot will be deleted."),
                         primaryButton: .destructive(Text(replace ? "Replace" : "Clear")) {
                             if replace { model.store() } else { model.clear() }
                         }, secondaryButton: .cancel())
        }
    }

    private func use(_ title: String, _ action: ClipboardSlots.Action) -> some View {
        Button(title) { model.use(action, close: close) }.accessibilityIdentifier("clipboards." + action.rawValue).disabled(!model.canUse(action))
    }

    private func slot(_ number: Int) -> some View {
        HStack(spacing: 10) {
            Text(number.formatted()).monospacedDigit().foregroundStyle(.secondary).frame(width: 20)
            if let item = model.items[number] {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Text(item.formatSummary)
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            } else if model.unreadable.contains(number) {
                Label("Unreadable", systemImage: "exclamationmark.triangle")
            } else {
                Text("Empty").foregroundStyle(.secondary)
            }
        }.frame(height: 34).accessibilityElement(children: .combine)
            .accessibilityFocused($focusedSlot, equals: number).tag(number)
    }
}
