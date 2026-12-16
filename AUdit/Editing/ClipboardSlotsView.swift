import SwiftUI

struct ClipboardSlotsView: View {
    @State var model: ClipboardSlots
    let close: @MainActor () -> Void
    @FocusState private var listFocused: Bool
    @State private var confirmation: Change?
    private enum Change: String, Identifiable {
        case replace, clear
        var id: Self { self }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Audio Clipboards").font(.title2.bold())
            HStack(alignment: .top, spacing: 18) {
                List(ClipboardLibrary.slots, id: \.self, selection: $model.selected) { id in
                    slot(id)
                }
                .listStyle(.bordered)
                .accessibilityLabel("Saved clipboards")
                .shortcutField("clipboards.slots")
                .frame(minWidth: 260, idealWidth: 290, minHeight: 386)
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
                    let duration = EditorTime.string(frame: item.frames, rate: item.rate)
                    Text(duration + " · " + item.channels.formatted() + " ch · " + item.rate.formatted() + " Hz")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            } else if model.unreadable.contains(number) {
                Label("Unreadable", systemImage: "exclamationmark.triangle")
            } else {
                Text("Empty").foregroundStyle(.secondary)
            }
        }.frame(height: 34).accessibilityElement(children: .combine).tag(number)
    }
}
