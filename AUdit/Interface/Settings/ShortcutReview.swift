import SwiftUI

/// Compare the exact preset used for dispatch. An absent binding and an
/// empty array both produce silence, but only the latter vetoes inheritance.
@MainActor struct ShortcutReview {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All actions"
        case additions = "New defaults"
        case inherited = "Inherited"
        case reassigned = "Reassigned"
        case cleared = "Explicitly cleared"
        case conflicts = "Conflicts"
        case unavailable = "Unavailable now"
        case unassigned = "Unassigned"
        var id: Self { self }
    }

    let preset: ShortcutPreset
    private var owners: [ShortcutChord: [ShortcutTarget]] = [:]
    private let additions = ShortcutPreset.additions

    init(_ preset: ShortcutPreset) {
        self.preset = preset
        for (key, chords) in preset.bindings {
            guard let target = ShortcutTarget(id: key) else { continue }
            for chord in chords { owners[chord, default: []].append(target) }
        }
    }

    func origin(_ target: ShortcutTarget) -> Filter {
        guard let keys = preset.bindings[target.id] else { return .unassigned }
        if keys.isEmpty { return .cleared }
        let defaults = ShortcutPreset.factory.bindings[target.id] ?? []
        return keys == defaults ? .inherited : .reassigned
    }

    /// A new key can be skipped on import, including one of multiple
    /// shortcuts for a single action. Show the actual owner, not just a
    /// count. Reuse the router's context and reservation tests.
    func issues(_ target: ShortcutTarget) -> [String] {
        let assigned = preset.bindings[target.id]
        guard assigned?.isEmpty != true else { return [] }
        let keys = assigned ?? additions[target] ?? []
        return keys.compactMap { chord -> String? in
            if ShortcutStore.isReserved(chord, for: target) {
                return chord.displayLabel + " is reserved by macOS."
            }
            let collisions = owners[chord]?.filter { $0 != target && $0.overlaps(target) } ?? []
            guard !collisions.isEmpty else { return nil }
            let names = collisions.map { "“" + $0.title + "”" }.sorted().joined(separator: ", ")
            return chord.displayLabel + " belongs to " + names + "."
        }
    }

    func includes(_ target: ShortcutTarget, in filter: Filter, availability: ShortcutAvailability) -> Bool {
        switch filter {
        case .all: true
        case .additions: additions[target] != nil
        case .inherited, .reassigned, .cleared: origin(target) == filter
        case .conflicts: !issues(target).isEmpty
        case .unavailable: availability.reason(target) != nil
        case .unassigned: preset.bindings[target.id]?.isEmpty ?? true
        }
    }

    func explanation(_ target: ShortcutTarget) -> String {
        var words: [String] = []
        if additions[target] != nil { words.append("New default.") }
        switch origin(target) {
        case .cleared: words.append("Cleared explicitly. Updates leave this action unassigned.")
        case .inherited: words.append(preset.name == ShortcutPreset.factory.name ? "Default assignment." : "Inherited from Default.")
        case .reassigned: words.append("Custom assignment.")
        default: words.append("Unassigned.")
        }
        words.append(contentsOf: issues(target))
        return words.joined(separator: " ")
    }

    struct Change: Identifiable {
        let target: ShortcutTarget
        let old: String
        let new: String
        let explanation: String
        let unchangedDefault: Bool
        var id: String { target.id }
    }

    func changes(from previous: ShortcutPreset, catalogue: Set<ShortcutTarget>) -> [Change] {
        func describe(_ chords: [ShortcutChord]?) -> String {
            guard let chords else { return "Unassigned" }
            return chords.isEmpty ? "Explicitly cleared" : chords.map(\.displayLabel).joined(separator: ", ")
        }
        let keys = Set(previous.bindings.keys).union(preset.bindings.keys).union(additions.keys.map(\.id))
        let titles = Dictionary(uniqueKeysWithValues: catalogue.map { ($0.id, $0) })
        return keys.compactMap { id -> Change? in
            guard let target = titles[id] ?? ShortcutTarget(id: id) else { return nil }
            let before = previous.bindings[id], after = preset.bindings[id]
            // A newly inherited key can already match the running layout.
            // Keep those rows available without obscuring actual changes.
            guard before != after || additions[target] != nil else { return nil }
            return Change(target: target, old: describe(before), new: describe(after), explanation: explanation(target),
                          unchangedDefault: before == after && issues(target).isEmpty)
        }.sorted { $0.target.title.localizedStandardCompare($1.target.title) == .orderedAscending }
    }
}

/// Inspect control states when the pane becomes active or the editor asks
/// for a refresh. Do not retain windows, perform actions or open sheets.
@MainActor struct ShortcutAvailability {
    // Keep a snapshot of text only. Retaining a control's action would
    // keep the window and its editing session alive after close.
    private enum State { case enabled, disabled(String) }
    private var live: [ShortcutTarget: State] = [:]
    private var aliases: [ShortcutTarget: State] = [:]
    private var contexts = Set<String>()
    private weak var editor: NSWindow?
    private var menus: ApplicationMenus?

    init() {}

    init(windows: [NSWindow], editor: NSWindow?, menus: ApplicationMenus?, router: InterfaceShortcuts) {
        self.editor = editor
        self.menus = menus
        for window in windows {
            contexts.insert(router.context(for: window))
            for action in router.controls(in: window) {
                let state: State = action.enabled ? .enabled : .disabled(action.disabledHelp ?? "This control is disabled in the open window.")
                // A control available in any one open document can be used.
                if action.enabled || live[action.target] == nil { live[action.target] = state }
                if let old = action.previousTarget, action.enabled || aliases[old] == nil { aliases[old] = state }
            }
        }
    }

    func reason(_ target: ShortcutTarget) -> String? {
        if let command = EditorCommand(rawValue: target.id) {
            return menus?.unavailableReason(command, in: editor)
        }
        switch live[target] ?? aliases[target] {
        case .enabled: return nil
        case let .disabled(message): return message
        case nil: break
        }
        if target.isMenuAction { return nil }
        if contexts.contains(where: target.applies(toScope:)) {
            if SettingsControlShortcuts.destinations[target] != nil { return nil }
            return "This control is hidden in the current view."
        }
        let scope = target.title.components(separatedBy: " › ").first ?? "the matching window"
        return "Open \(scope) to use this shortcut."
    }
}

struct ShortcutChangeReview: View {
    static let scope = "Review Shortcut Changes"
    let previousName: String
    let destination: ShortcutPreset
    let changes: [ShortcutReview.Change]
    let replacing: Bool
    let cancel: () -> Void
    let apply: () -> Void
    @State private var query = ""
    @State private var includeDefaults = false

    var body: some View {
        let reset = destination.name == ShortcutPreset.factory.name
        let rows = includeDefaults ? changes : changes.filter { !$0.unchangedDefault }
        let visible = rows.filter {
            query.isEmpty || [$0.target.title, $0.old, $0.new, $0.explanation].contains { $0.localizedStandardContains(query) }
        }
        VStack(alignment: .leading, spacing: 12) {
            Text("Switch from “\(previousName)” to “\(destination.name)”").font(.headline).accessibilityAddTraits(.isHeader)
            if reset { Text("Your custom preset stays in the Preset menu.") }
            else if replacing { Text("Importing replaces the saved preset with this name.") }
            HStack {
                TextField("Search changes", text: $query).textFieldStyle(.roundedBorder).accessibilityIdentifier("shortcuts.searchChanges")
                Text("\(visible.count) of \(rows.count)").monospacedDigit()
            }
            if changes.contains(where: \.unchangedDefault) {
                Toggle("Include unchanged new defaults", isOn: $includeDefaults)
                    .accessibilityIdentifier("shortcuts.unchanged")
            }
            List(visible) { change in
                VStack(alignment: .leading, spacing: 4) {
                    Text(change.target.title).fontWeight(.medium)
                    Text(change.old + " → " + change.new)
                    Text(change.explanation).foregroundStyle(.secondary).font(.callout)
                }.accessibilityElement(children: .combine).padding(.vertical, 4)
            }
            .overlay {
                if visible.isEmpty { Text(rows.isEmpty ? "All assignments match." : "No matching changes.").foregroundStyle(.secondary) }
            }.accessibilityLabel("Shortcut changes").shortcutField("shortcuts.changes")
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction).accessibilityIdentifier("shortcuts.cancelReview")
                Button(reset ? "Restore Default Preset" : "Apply Preset", action: apply)
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("shortcuts.applyReview")
            }
        }.padding(18).frame(minWidth: 500, idealWidth: 600, minHeight: 360, idealHeight: 500)
            .shortcutScope(Self.scope)
    }
}
