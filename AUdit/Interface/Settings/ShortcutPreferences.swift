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
    @State private var filter = ShortcutReview.Filter.all
    @State private var availability = ShortcutAvailability()
    @State private var selected: ShortcutTarget? = ShortcutTarget(.playPause)
    @State private var editing: Assignment?
    @State private var naming = false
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

    private func matches(_ review: ShortcutReview) -> [ShortcutTarget] {
        catalogue.filter {
            guard review.includes($0, in: filter, availability: availability) else { return false }
            return search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) ||
                store.shortcuts(for: $0).contains {
                    $0.spokenLabel.localizedCaseInsensitiveContains(search) || $0.label.localizedCaseInsensitiveContains(search)
                        || $0.displayLabel.localizedCaseInsensitiveContains(search)
                }
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        @Bindable var preferences = store
        let review = ShortcutReview(store.active)
        let commands = matches(review)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Preset", selection: Binding(get: { store.activeName }, set: { store.select($0) })) {
                    ForEach(store.presets) { preset in
                        Text(preset.name).tag(preset.name)
                            .accessibilityIdentifier(ShortcutTarget.presetChoice(preset.name, in: PresetNameMigration.shortcuts).presetChoiceIdentifier)
                    }
                }.accessibilityIdentifier("shortcuts.preset")
                Menu("Manage") {
                    Button("Duplicate Preset…") { failure = nil; naming = true }
                    Button("Restore Default Preset") { imported = .factory }
                        .disabled(store.activeName == ShortcutPreset.factory.name)
                    Divider()
                    Button("Import Preset…") { importFile() }
                    Button("Export Preset…") { exportFile() }
                    Divider()
                    Toggle("Warn About VoiceOver Shortcuts", isOn: $preferences.warnAboutVoiceOverShortcuts)
                }.fixedSize().accessibilityIdentifier("MenuButton")
            }
            if let failure {
                // An unreadable import or a write error belongs to Manage.
                // Keep the existing layout and the command list usable.
                HStack(alignment: .firstTextBaseline) {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .lineLimit(3).truncationMode(.middle)
                        .help(failure).accessibilityLabel(failure)
                    Spacer(minLength: 4)
                    Button("Dismiss", systemImage: "xmark") { self.failure = nil }
                        .labelStyle(.iconOnly).accessibilityIdentifier("shortcuts.dismissError")
                }
            }
            HStack {
                TextField("Search commands or shortcuts", text: $search)
                    .textFieldStyle(.roundedBorder)
                    // Keep the original shortcut target, previously
                    // supplied by the empty field's placeholder.
                    .accessibilityIdentifier("Search commands or shortcuts")
                    .accessibilityLabel("Search commands or shortcuts")
                Picker("Filter shortcuts", selection: $filter) {
                    ForEach(ShortcutReview.Filter.allCases) { choice in Text(choice.rawValue).tag(choice) }
                }.labelsHidden().frame(width: 158).accessibilityIdentifier("shortcuts.filter")
                Button("Refresh Controls", systemImage: "arrow.clockwise") {
                    InterfaceShortcuts.shared.discoverOpenWindows()
                    refresh()
                }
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
            if let selected, commands.contains(selected) {
                let explanation = review.explanation(selected)
                let availability = availability.reason(selected)
                Text([explanation, availability].compactMap { $0 }.joined(separator: " "))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            } else if commands.isEmpty {
                HStack {
                    Text("No matching shortcuts.").foregroundStyle(.secondary)
                    Button("Show All") { filter = .all; search = "" }.accessibilityIdentifier("shortcuts.showAll")
                }
            }
            HStack {
                if let selected, commands.contains(selected) {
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
        .padding(14)
        .task { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if let window = note.object as? NSWindow, window.identifier?.rawValue == "AUdit.Surface.AUdit Settings" {
                Task { @MainActor in refresh() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.request)) { note in
            guard let target = note.object as? ShortcutTarget, store === ShortcutStore.shared else { return }
            filter = .all
            search = target.title
            selected = target
            editing = Assignment(command: target)
        }
        .sheet(item: $editing) { ShortcutAssignment(command: $0.command, original: $0.original, store: store) }
        .sheet(item: $imported) { preset in
            ShortcutChangeReview(previousName: store.activeName, destination: preset,
                                 changes: ShortcutReview(preset).changes(from: store.active, catalogue: catalogue),
                                 replacing: store.presets.contains { $0.name == preset.name },
                                 cancel: { imported = nil }, apply: {
                if preset.name == ShortcutPreset.factory.name {
                    store.select(ShortcutPreset.factory.name)
                    imported = nil
                } else { apply(preset) }
            })
                .modifier(VoiceOverShortcutConfirmation(warning: $importWarning) { apply(preset, approval: $0) })
        }
        .sheet(isPresented: $naming) { ShortcutPresetCopy(store: store) }
        .onChange(of: store.activeName) { failure = nil }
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

    private func refresh() {
        let router = InterfaceShortcuts.shared
        availability = ShortcutAvailability(windows: NSApp.orderedWindows.filter { $0.isVisible && !$0.isMiniaturized },
                                            editor: ApplicationActions.lastEditorWindow,
                                            menus: ApplicationActions.auxiliaryMenus, router: router)
    }

    private func summary(_ chords: [ShortcutChord], for command: ShortcutTarget, spoken: Bool) -> String {
        chords.map { chord in
            let name = spoken ? chord.spokenLabel : chord.displayLabel
            return ShortcutStore.isReserved(chord, for: command) ? "\(name) (system)" : name
        }.joined(separator: ", ")
    }

    private func importFile() {
        failure = nil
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
        failure = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = store.activeName + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try store.exportData().write(to: url, options: .atomic) } catch { failure = error.localizedDescription }
    }
}

/// Keep the draft intact until the store has accepted it. In particular,
/// a duplicate name must not dismiss the sheet and discard what was typed.
struct ShortcutPresetCopy: View {
    static let scope = "Duplicate Shortcut Preset"
    let store: ShortcutStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var failure: String?
    @FocusState private var focused: Bool

    var body: some View {
        let issue = failure ?? (name.isEmpty ? nil : store.duplicateNameProblem(name))
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.scope).font(.headline)
            TextField("Preset name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .shortcutField("shortcuts.copyName")
                .accessibilityHint(issue ?? "")
                .onChange(of: name) { failure = nil }
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction).accessibilityIdentifier("shortcuts.cancelCopy")
                Button("Duplicate") {
                    do {
                        try store.duplicate(name: name)
                        dismiss()
                    } catch {
                        failure = error.localizedDescription
                        focused = true
                    }
                }
                .disabled(name.isEmpty || issue != nil)
                .keyboardShortcut(.defaultAction).accessibilityIdentifier("shortcuts.copy")
            }
        }
        .padding(20).frame(width: 410)
        .shortcutScope(Self.scope)
        .onAppear { focused = true }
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
    // Keys used in a disjoint sheet survive reassignment. Identify those
    // owners separately so the confirmation describes exactly what moves.
    private var otherContexts: [String] {
        store.targets(for: chord).filter { !$0.overlaps(command) }.map(\.title).sorted()
    }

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
                }.frame(maxWidth: 170).accessibilityIdentifier("PopUpButton")
                ForEach([ShortcutModifiers.command, .shift, .option, .control], id: \.self) { flag in
                    Toggle(flagName(flag), isOn: Binding(get: { chord.modifiers.contains(flag) }, set: { enabled in
                        var flags = chord.modifiers
                        if enabled { flags.insert(flag) } else { flags.remove(flag) }
                        chord = ShortcutChord(chord.key, flags, heldKey: chord.heldKey)
                    })).accessibilityIdentifier(flagName(flag))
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
                Text("Reassigning removes this shortcut from \(conflicts.map { "“" + $0.title + "”" }.joined(separator: ", ")).")
            }
            if !otherContexts.isEmpty {
                Text("Also used in other windows: \(otherContexts.joined(separator: ", "))")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
