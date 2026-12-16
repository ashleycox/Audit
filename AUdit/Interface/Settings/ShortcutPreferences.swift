import SwiftUI
import UniformTypeIdentifiers

struct ShortcutPreferences: View {
    let store: ShortcutStore
    init(store: ShortcutStore = .shared) { self.store = store }

    private static let request = Notification.Name("RevealKeyboardShortcut")

    static func reveal(_ target: ShortcutTarget) {
        InterfaceShortcuts.shared.register([target])
        _ = ApplicationActions.run(.showShortcuts)
        // Wait for the hosting controller to subscribe on first presentation.
        Task { @MainActor in
            NotificationCenter.default.post(name: request, object: target)
        }
    }

    private struct Assignment: Identifiable {
        let id = UUID()
        let command: ShortcutTarget
        var original: ShortcutChord?
    }

    @State private var search = ""
    @State private var selected: ShortcutTarget? = ShortcutTarget(.playPause)
    @State private var editing: Assignment?
    @State private var naming = false
    @State private var proposedName = ""
    @State private var imported: ShortcutPreset?
    @State private var failure: String?
    @State private var importWarning: VoiceOverShortcutWarning?

    private var catalogue: Set<ShortcutTarget> {
        Set(EditorCommand.allCases.map(ShortcutTarget.init))
            .union(InterfaceShortcuts.shared.known)
            .union(store.active.bindings.keys.compactMap(ShortcutTarget.init(id:)))
            .filter { target in
                // Imported bindings can still carry these identifiers on a build without
                // an updater. Leave the bindings intact while hiding the unavailable actions.
                guard let command = EditorCommand(rawValue: target.id), command.isUpdateCommand else { return true }
                return ApplicationActions.auxiliaryMenus?.offers(command) == true
            }
    }

    private var matches: [ShortcutTarget] {
        catalogue.filter {
            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) ||
                store.shortcuts(for: $0).contains {
                    $0.spokenLabel.localizedCaseInsensitiveContains(search) || $0.label.localizedCaseInsensitiveContains(search)
                        || $0.displayLabel.localizedCaseInsensitiveContains(search)
                }
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        @Bindable var preferences = store
        let commands = matches
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Preset", selection: Binding(get: { store.activeName }, set: { store.select($0) })) {
                    ForEach(store.presets) { preset in
                        Text(preset.name).tag(preset.name)
                            .accessibilityIdentifier(ShortcutTarget.presetChoice(preset.name, in: PresetNameMigration.shortcuts).presetChoiceIdentifier)
                    }
                }.accessibilityIdentifier("PopUpButton")
                Menu("Manage") {
                    Button("Duplicate Preset…") { proposedName = ""; naming = true }
                    Button("Restore Default Preset") { store.select(ShortcutPreset.factory.name) }
                    Divider()
                    Button("Import Preset…") { importFile() }
                    Button("Export Preset…") { exportFile() }
                    Divider()
                    Toggle("Warn About VoiceOver Shortcuts", isOn: $preferences.warnAboutVoiceOverShortcuts)
                }.fixedSize()
            }
            HStack {
                TextField("Search commands or shortcuts", text: $search).textFieldStyle(.roundedBorder)
                Button("Refresh Controls", systemImage: "arrow.clockwise") { InterfaceShortcuts.shared.discoverOpenWindows() }
                    .labelStyle(.iconOnly).helpTag("Find controls in open windows and sheets")
            }
            ShortcutCatalogue(rows: commands.map { command in
                let chords = store.shortcuts(for: command)
                let spoken = chords.isEmpty ? "Unassigned" : summary(chords, for: command, spoken: true)
                return .init(target: command, bindings: summary(chords, for: command, spoken: false),
                             spoken: command.title + ", " + spoken)
            }, selection: $selected)
                .background { ShortcutCatalogueMarker() }
                .border(.separator).accessibilityLabel("Commands and shortcuts").accessibilityIdentifier("shortcutCatalogue")
                .onChange(of: commands) { _, commands in
                    if let selected, commands.contains(selected) { return }
                    selected = commands.first
                }
            HStack {
                if let selected {
                    let shortcuts = store.shortcuts(for: selected)
                    Button("Add Shortcut…") { editing = Assignment(command: selected) }
                    ShortcutBindingMenu(title: "Edit Shortcut", identifier: "shortcuts.edit", bindings: shortcuts) {
                        editing = Assignment(command: selected, original: $0)
                    }.fixedSize()
                    // The former SwiftUI Remove Shortcut menu used the second menu-button identifier.
                    ShortcutBindingMenu(title: "Remove Shortcut", identifier: "MenuButton (2)", bindings: shortcuts) {
                        store.remove($0, from: selected)
                    }.fixedSize()
                }
            }
        }
        .padding(16)
        .onReceive(NotificationCenter.default.publisher(for: Self.request)) { note in
            guard let target = note.object as? ShortcutTarget, store === ShortcutStore.shared else { return }
            search = target.title
            selected = target
            editing = Assignment(command: target)
        }
        .sheet(item: $editing) { ShortcutAssignment(command: $0.command, original: $0.original, store: store) }
        .sheet(item: $imported) { preset in
            VStack(alignment: .leading, spacing: 12) {
                Text("Switch to “\(preset.name)”").font(.headline)
                Text("Changes from “\(store.activeName)”").foregroundStyle(.secondary)
                let changed = catalogue.union(preset.bindings.keys.compactMap(ShortcutTarget.init(id:))).sorted { $0.title < $1.title }.filter { store.shortcuts(for: $0) != (preset.bindings[$0.id] ?? []) }
                if changed.isEmpty { Text("All assignments match.") }
                else {
                    List(changed) { command in
                        VStack(alignment: .leading) {
                            Text(command.title)
                            Text("\(labels(store.shortcuts(for: command))) → \(labels(preset.bindings[command.id] ?? []))")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if store.presets.contains(where: { $0.name == preset.name }) {
                    Text("Import replaces the saved preset with this name.")
                }
                HStack {
                    Spacer()
                    Button("Cancel") { imported = nil }.keyboardShortcut(.cancelAction)
                    Button("Apply Preset") { apply(preset) }.keyboardShortcut(.defaultAction)
                }
            }.padding(20).frame(width: 450, height: 340)
                .modifier(VoiceOverShortcutConfirmation(warning: $importWarning) { apply(preset, approval: $0) })
        }
        .alert("Duplicate Shortcut Preset", isPresented: $naming) {
            TextField("Preset name", text: $proposedName)
            Button("Cancel", role: .cancel) {}
            Button("Duplicate") { do { try store.duplicate(name: proposedName) } catch { failure = error.localizedDescription } }
        }
        .alert("Shortcut Preset", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    // Use the store's import validation for both the first attempt and approval retries. The
    // view retains the warning so the user can decide whether to apply it.
    private func apply(_ preset: ShortcutPreset, approval: VoiceOverShortcutApproval? = nil) {
        do {
            try store.applyImported(preset, voiceOverApproval: approval)
            imported = nil
        } catch let warning as VoiceOverShortcutWarning {
            importWarning = warning
        } catch {
            imported = nil
            failure = error.localizedDescription
        }
    }

    private func labels(_ list: [ShortcutChord]) -> String {
        list.isEmpty ? "Unassigned" : list.map(\.displayLabel).joined(separator: ", ")
    }

    private func summary(_ chords: [ShortcutChord], for command: ShortcutTarget, spoken: Bool) -> String {
        chords.map { chord in
            let name = spoken ? chord.spokenLabel : chord.displayLabel
            return ShortcutStore.isReserved(chord, for: command) ? "\(name) (system)" : name
        }.joined(separator: ", ")
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let data = try await Self.load(url)
                imported = try store.imported(data)
            } catch { failure = error.localizedDescription }
        }
    }

    @concurrent private static func load(_ url: URL) async throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: ShortcutStore.maximumPresetBytes + 1) ?? Data()
    }

    private func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = store.activeName + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try store.exportData().write(to: url, options: .atomic) } catch { failure = error.localizedDescription }
    }
}

struct ShortcutAssignment: View {
    @Environment(\.dismiss) private var dismiss
    let command: ShortcutTarget
    let original: ShortcutChord?
    let store: ShortcutStore
    @State private var chord: ShortcutChord
    @State private var printedSymbol: ShortcutChord?
    @State private var error: String?
    @State private var warning: VoiceOverShortcutWarning?

    init(command: ShortcutTarget, original: ShortcutChord? = nil, store: ShortcutStore) {
        self.command = command
        self.original = original
        self.store = store
        _chord = State(initialValue: original ?? ShortcutChord(""))
    }

    private var conflicts: [ShortcutTarget] { store.conflicts(chord, with: command) }
    private var alreadyAssigned: Bool { store.shortcuts(for: command).contains(chord) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(original.map { "Edit \($0.displayLabel) for \(command.title)" } ?? "Shortcut for \(command.title)").font(.headline)
            ShortcutCapture { captured, symbol in
                chord = ShortcutChord(captured.key, captured.modifiers, heldKey: chord.heldKey)
                printedSymbol = symbol
                error = nil
            }.frame(height: 32)
            HStack {
                Picker("Key", selection: $chord) {
                    Text("Choose a key").tag(ShortcutChord("", chord.modifiers, heldKey: chord.heldKey))
                    if let printedSymbol, !chord.modifiers.isEmpty {
                        Text("\(printedSymbol.label) without modifiers").tag(ShortcutChord(printedSymbol.key, heldKey: chord.heldKey))
                    }
                    ForEach(keyChoices, id: \.self) { key in
                        Text(ShortcutChord(key).label).accessibilityLabel(ShortcutChord(key).spokenLabel)
                            .tag(ShortcutChord(key, chord.modifiers, heldKey: chord.heldKey))
                    }
                }.frame(maxWidth: 170)
                ForEach([ShortcutModifiers.command, .shift, .option, .control], id: \.self) { flag in
                    Toggle(flagName(flag), isOn: Binding(get: { chord.modifiers.contains(flag) }, set: { enabled in
                        var flags = chord.modifiers
                        if enabled { flags.insert(flag) } else { flags.remove(flag) }
                        chord = ShortcutChord(chord.key, flags, heldKey: chord.heldKey)
                    }))
                }
            }
            if command.acceptsHeldShortcut {
                Picker("Held Key", selection: Binding(get: { chord.heldKey }, set: { heldKey in
                    chord = ShortcutChord(chord.key, chord.modifiers, heldKey: heldKey)
                })) {
                    Text("None").tag(nil as String?)
                    ForEach(Self.standardKeys, id: \.self) { key in
                        Text(ShortcutChord(key).label).accessibilityLabel(ShortcutChord(key).spokenLabel).tag(key as String?)
                    }
                }.frame(maxWidth: 170).accessibilityIdentifier("shortcuts.heldKey")
                .helpTag("Hold this key, then press the shortcut key.")
                if chord.heldKey == chord.key { Text("Choose a different held key.").foregroundStyle(.secondary) }
            }
            LabeledContent("Shortcut", value: chord.key.isEmpty ? "Unassigned" : chord.displayLabel)
                .accessibilityValue(chord.key.isEmpty ? "Unassigned" : chord.spokenLabel)
            if !chord.key.isEmpty && ShortcutStore.isReserved(chord, for: command) { Text("This shortcut is reserved by macOS.").foregroundStyle(.secondary) }
            if !conflicts.isEmpty {
                Text("Assigned to \(conflicts.map(\.title).joined(separator: ", ")). Reassigning removes it from that command.")
            }
            if alreadyAssigned && original != chord { Text("This shortcut is already assigned to this command.") }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(conflicts.isEmpty ? (original == nil ? "Assign" : "Save Change") : "Reassign") { assign() }
                    .accessibilityIdentifier("shortcuts.assign")
                    .disabled(!chord.isValid || alreadyAssigned || ShortcutStore.isReserved(chord, for: command))
            }
        }.padding(20).frame(minWidth: 520).shortcutScope("Assign Shortcut")
            .modifier(VoiceOverShortcutConfirmation(warning: $warning) { assign(approval: $0) })
    }

    private func assign(approval: VoiceOverShortcutApproval? = nil) {
        do {
            try store.assign(chord, to: command, replacing: original, replacingConflict: !conflicts.isEmpty, voiceOverApproval: approval)
            dismiss()
        } catch let overlap as VoiceOverShortcutWarning {
            warning = overlap
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static let standardKeys: [String] = {
        let punctuation = (33...126).compactMap(UnicodeScalar.init).filter { !CharacterSet.alphanumerics.contains($0) }
        return Array("abcdefghijklmnopqrstuvwxyz0123456789").map(String.init) + punctuation.map(String.init) + ShortcutChord.specialKeys.map(\.name)
    }()

    private var keyChoices: [String] {
        var keys = Self.standardKeys
        for key in [chord.key, printedSymbol?.key].compactMap({ $0 }) where !key.isEmpty && !keys.contains(key) {
            keys.append(key)
        }
        return keys
    }

    private func flagName(_ flag: ShortcutModifiers) -> String {
        switch flag {
        case .command: "Cmd"
        case .shift: "Shift"
        case .option: "Option"
        default: "Ctrl"
        }
    }
}

struct ShortcutCapture: NSViewRepresentable {
    var received: (ShortcutChord, ShortcutChord?) -> Void

    final class CaptureButton: NSButton {
        var received: ((ShortcutChord, ShortcutChord?) -> Void)?
        private(set) var recording = false

        @objc func start() {
            recording = true
            title = "Press a shortcut"
            window?.makeFirstResponder(self)
        }
        override func accessibilityPerformPress() -> Bool {
            guard isEnabled, window != nil else { return false }
            start()
            return true
        }
        override var acceptsFirstResponder: Bool { true }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            record(event) || super.performKeyEquivalent(with: event)
        }
        override func keyDown(with event: NSEvent) {
            if !record(event) { super.keyDown(with: event) }
        }
        // Capture a chord only in an active recording session. Normal key handling resumes
        // when the chord is delivered.
        func record(_ event: NSEvent) -> Bool {
            guard recording, let chord = ShortcutChord(event: event) else { return false }
            accept(chord, printedSymbol: ShortcutChord.producedGlyph(in: event))
            return true
        }
        func accept(_ chord: ShortcutChord, printedSymbol: ShortcutChord? = nil) {
            received?(chord, printedSymbol)
            recording = false
            title = "Record Shortcut"
        }
        override func resignFirstResponder() -> Bool {
            recording = false
            title = "Record Shortcut"
            return super.resignFirstResponder()
        }
    }

    func makeNSView(context: Context) -> CaptureButton {
        let button = CaptureButton(title: "Record Shortcut", target: nil, action: #selector(CaptureButton.start))
        button.target = button
        button.bezelStyle = .rounded
        button.setAccessibilityIdentifier("Record Shortcut")
        button.setAccessibilityHelp("Activate, then type the shortcut you want to assign.")
        return button
    }
    func updateNSView(_ view: CaptureButton, context: Context) { view.received = received }
}
