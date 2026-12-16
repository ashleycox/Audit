import AppKit
import SwiftUI

@MainActor
final class CommandPalette: NSWindowController, NSWindowDelegate {
    static let showUnavailableKey = "commandPaletteShowUnavailable"
    static let showKeysKey = "commandPaletteShowShortcuts"
    private static var current: CommandPalette?
    private weak var originWindow: NSWindow?
    private let previousFocus: WindowFocus
    private let requiresOwner: Bool

    static func show(in owner: NSWindow?, menus: ApplicationMenus) -> Bool {
        if let current {
            if current.originWindow === owner || current.window === owner {
                current.showWindow(nil)
                current.window?.makeKey()
                return true
            }
            // A second editor must not dispatch through the previous one's
            // palette, even if both documents have the same filename.
            current.close()
        }
        guard owner?.attachedSheet == nil, owner?.sheetParent == nil, NSApp.modalWindow == nil else { return false }
        let controller = CommandPalette(owner: owner, menus: menus)
        current = controller
        controller.showWindow(nil)
        controller.window?.makeKey()
        return true
    }

    private init(owner: NSWindow?, menus: ApplicationMenus) {
        originWindow = owner
        previousFocus = WindowFocus(owner)
        requiresOwner = owner != nil
        let document = owner?.windowController?.document as? NSDocument
        let project = document?.activeTimeline?.preferences
        let commands = menus.paletteCommands.filter { $0 != .saveProjectAs || !(document is TimelineDocument) }
        let locations = Dictionary(uniqueKeysWithValues: commands.map { ($0, menus.commandLocation($0)) })
        let content = CommandPaletteView(commands: commands,
            title: { [weak owner] in menus.paletteTitle($0, in: owner) },
            available: { [weak owner] in menus.canRunPaletteCommand($0, in: owner) },
            execute: { command in
                Self.current?.run(command, menus: menus)
            }, close: { Self.current?.close() },
            reason: { [weak owner] command in menus.unavailableReason(command, in: owner) },
            announce: { [weak owner] text in
                let doc = owner?.windowController?.document as? NSDocument
                let speech = doc?.activeTimeline?.speech ?? (doc as? SoundDocument)?.session?.speech ?? EditorSpeech()
                speech.speak(text)
            }, history: CommandHistory(application: project?.local ?? menus.commandDefaults, project: project),
            location: { locations[$0] ?? "" }, target: { [weak document, weak owner] command in
                if owner?.firstResponder is NSTextView { return "Text field" }
                if let timeline = document?.activeTimeline {
                    let tracks = timeline.project.tracks.filter { timeline.selectedTracks.contains($0.id) }
                    if [.cutAllTracks, .deleteAllTracks, .previewCutAllTracks, .measureCutAllTracks].contains(command) { return "All tracks" }
                    let name = tracks.count == 1 ? timeline.trackNames[tracks[0]] : "\(tracks.count) selected tracks"
                    return document.map { $0.displayName + " · " + name } ?? name
                }
                return document?.displayName ?? "AUdit"
            },
            destinations: CommandDirectory.items(in: owner, menus: menus),
            loadMore: { [weak owner] in
                // Use the same scan as Add Plug-in. PluginHealth coalesces
                // concurrent requests and reuses unchanged health records.
                let records: [PluginHealth.Record]
                do { records = try await PluginHealth.shared.scan() }
                catch { records = await PluginHealth.shared.list() }
                guard !Task.isCancelled else { return [] }
                return CommandDirectory.plugins(records, in: owner, menus: menus)
            })
        let defaults = (owner?.windowController?.document as? NSDocument)?.activeTimeline?.defaults ?? menus.commandDefaults
        let window = NSPanel(contentViewController: ShortcutSurface.hosting(content.defaultAppStorage(defaults)))
        window.styleMask = [.titled, .closable, .resizable, .utilityWindow]
        RelatedDocumentWindows.shared.attach(window, to: document, title: "Run Command")
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        if let owner {
            NotificationCenter.default.addObserver(self, selector: #selector(ownerClosing(_:)), name: NSWindow.willCloseNotification, object: owner)
        }
    }

    // Restore the previous responder before dispatch. Native text edits and other commands
    // must execute in the originating window.
    private func run(_ command: EditorCommand, menus: ApplicationMenus) {
        let owner = originWindow
        close()
        // If the owner closed, never send the pending command to a newly
        // active document. A new sheet also takes priority over the palette.
        guard !requiresOwner || owner?.isVisible == true, owner?.attachedSheet == nil else { return }
        if let owner {
            owner.makeKey()
            restoreFocus(in: owner)
        }
        _ = menus.runPaletteCommand(command, in: owner)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func ownerClosing(_ notification: Notification) {
        originWindow = nil
        close()
    }

    func windowWillClose(_ notification: Notification) {
        Self.current = nil
        guard NSApp.keyWindow == nil || window?.isKeyWindow == true, let owner = originWindow, owner.isVisible else { return }
        owner.makeKey()
        restoreFocus(in: owner)
    }

    private func restoreFocus(in owner: NSWindow) {
        guard !previousFocus.restore(in: owner) else { return }
        if let editor = owner as? DocumentWindow, editor.firstResponder === editor {
            _ = editor.focusAudioEditor()
        } else {
            WindowFocus.focusFirstControl(in: owner)
        }
    }
}

struct CommandPaletteView: View {
    let commands: [EditorCommand]
    let title: (EditorCommand) -> String
    let available: (EditorCommand) -> Bool
    let execute: (EditorCommand) -> Void
    let close: () -> Void
    var reason: (EditorCommand) -> String? = { _ in nil }
    var announce: (String) -> Void = { _ in }
    var history: CommandHistory?
    var location: (EditorCommand) -> String = { _ in "" }
    var target: (EditorCommand) -> String = { _ in "" }

    var destinations: [CommandDestination] = []
    var loadMore: (@MainActor () async -> [CommandDestination])?
    @State private var additional: [CommandDestination] = []

    static let targets = Set([
        ("search", "Search commands", "Focus"), ("results", "Matching commands", "Focus"),
        ("projectPin", "Pin or unpin in project", "Activate"), ("recent", "Recent searches", "Activate"),
        ("pin", "Pin or Unpin", "Activate"), ("shortcut", "Shortcut…", "Activate"),
        ("help", "Help", "Activate"), ("run", "Run", "Activate"), ("explain", "Read Explanation", "Activate")
    ].map { ShortcutTarget(kind: "control", context: "Run Command", name: "commandPalette." + $0.0, action: $0.2, label: $0.1) })

    @AppStorage(CommandPalette.showUnavailableKey) private var showUnavailable = true
    @AppStorage(CommandPalette.showKeysKey) private var showShortcuts = true
    @State private var query = ""
    @State private var selection: String?
    @FocusState private var searching: Bool
    @AccessibilityFocusState(for: .voiceOver) private var readingSearch: Bool

    // Save raw command values so labels can reflect current document state or change after a
    // menu rename.
    private var pins: Set<String> { history?.pinned ?? [] }
    private var visible: [CommandMatch] {
        CommandSearch(query).matches(in: commands, destinations: destinations + additional,
                                     title: title, menu: location, pins: pins, recent: history?.recent ?? [],
                                     showUnavailable: showUnavailable, available: available)
    }

    private func enabled(_ row: CommandMatch) -> Bool {
        row.command.map(available) ?? row.destination?.available() ?? false
    }

    private func explanation(_ row: CommandMatch) -> String {
        if let command = row.command { return reason(command) ?? row.hint }
        return row.destination?.unavailableReason() ?? "This action is unavailable in the current window."
    }

    var body: some View {
        let rows = visible
        let chosen = rows.first { $0.id == selection }
        let selected = chosen?.command
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Search commands", text: $query).textFieldStyle(.roundedBorder).focused($searching)
                    .accessibilityIdentifier("commandPalette.search")
                    .accessibilityFocused($readingSearch)
                    .helpTag("Search commands, settings, presets, documents and Help. Use the arrow keys to choose a result and Return to open it.")
                    .onKeyPress(.downArrow) { moveSelection(in: rows, by: 1) }
                    .onKeyPress(.upArrow) { moveSelection(in: rows, by: -1) }
                    .onSubmit(runSelected)
                if let history {
                    Menu("Recent searches", systemImage: "clock.arrow.circlepath") {
                        ForEach(history.searches, id: \.self) { text in
                            Button(text) { query = text; searching = true }
                        }
                        Divider()
                        Button("Clear Recent Searches and Commands") { history.clear() }
                    }.labelStyle(.iconOnly).accessibilityIdentifier("commandPalette.recent")
                        .disabled(history.recent.isEmpty && history.searches.isEmpty)
                }
            }
            Table(rows, selection: $selection) {
                TableColumn("Result") { row in result(row) }
            }
            .tableColumnHeaders(.hidden)
            .accessibilityLabel("Matching commands")
            .shortcutField("commandPalette.results")
            .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
                guard let id = ids.first, let row = rows.first(where: { $0.id == id }) else { return }
                run(row)
            }
            .overlay {
                if rows.isEmpty { Text("No matching commands").foregroundStyle(.secondary) }
            }
            if let chosen {
                if let selected, !target(selected).isEmpty {
                    Text(target(selected)).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                }
                if enabled(chosen) {
                    Text(chosen.hint).fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(alignment: .top) {
                        Text(explanation(chosen)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Button("Read Explanation", systemImage: "speaker.wave.2") { announce(explanation(chosen)) }
                            .labelStyle(.iconOnly)
                            .accessibilityIdentifier("commandPalette.explain")
                            .helpTag("Read why this command is unavailable.")
                    }
                }
            }
            HStack {
                if let history, chosen?.destination == nil {
                    Button(selected.map { history.personal.contains($0.rawValue) } == true ? "Unpin" : "Pin") {
                        if let selected { history.toggle(selected, inProject: false) }
                    }.accessibilityIdentifier("commandPalette.pin").disabled(selected == nil)
                        .helpTag("Put this command first among equally close matches on this Mac.")
                    if history.isProject {
                        Button(selected.map { history.additions.contains($0.rawValue) } == true ? "Unpin in Project" : "Pin in Project") {
                            if let selected { history.toggle(selected, inProject: true) }
                        }.accessibilityIdentifier("commandPalette.projectPin").disabled(selected == nil)
                    }
                }
                Button("Shortcut…") {
                    guard let shortcut = chosen?.shortcut else { return }
                    close()
                    ShortcutPreferences.reveal(shortcut)
                }.accessibilityIdentifier("commandPalette.shortcut").disabled(chosen?.shortcut == nil)
                Button("Help") {
                    if let item = chosen?.destination { HelpDestination.open(item.help, fallback: item.title) }
                    else if let selected { HelpDestination.open([selected.helpTopic(menu: location(selected))], fallback: title(selected)) }
                }.accessibilityIdentifier("commandPalette.help").disabled(chosen == nil)
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Run", action: runSelected).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("commandPalette.run").disabled(chosen.map(enabled) != true)
                    .helpTag("Run the selected command in the window you opened this list from.")
            }
        }.padding(16).frame(minWidth: history?.isProject == true ? 540 : 450, idealWidth: 580, minHeight: 340, idealHeight: 440)
            .shortcutScope("Run Command")
            .onAppear {
                selection = initial(in: rows)
                searching = true
                readingSearch = true
            }
            .task {
                // Local Help must be searchable immediately even while
                // the plug-in host is validating a new component.
                if let loadMore {
                    let topics = await HelpDestination.topics.value
                    guard !Task.isCancelled else { return }
                    additional = CommandDirectory.topics(topics)
                    let plugins = await loadMore()
                    guard !Task.isCancelled else { return }
                    additional += plugins
                }
            }
            .onChange(of: query) { selection = initial(in: rows) }
            .onChange(of: rows.map(\.id)) {
                if !rows.contains(where: { $0.id == selection }) { selection = initial(in: rows) }
            }
    }

    private func initial(in rows: [CommandMatch]) -> String? {
        query.isEmpty ? (rows.first(where: enabled) ?? rows.first)?.id : rows.first?.id
    }

    @ViewBuilder private func result(_ row: CommandMatch) -> some View {
        HStack {
            if pins.contains(row.id) { Image(systemName: "pin").accessibilityLabel("Pinned") }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).lineLimit(2)
                let detail = row.command.map(details) ?? row.path
                if !detail.isEmpty { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer()
            if showShortcuts, let target = row.shortcut {
                let keys = row.command?.menuShortcuts(in: .shared) ?? ShortcutStore.shared.availableShortcuts(for: target)
                if !keys.isEmpty {
                    Text(keys.map(\.displayLabel).joined(separator: ", ")).foregroundStyle(.secondary)
                }
            }
            if !enabled(row) { Text("Unavailable").foregroundStyle(.secondary) }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("commandPalette.command." + row.id)
        .helpTag(row.hint)
    }

    private func moveSelection(in rows: [CommandMatch], by step: Int) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        guard let current = rows.firstIndex(where: { $0.id == selection }) else {
            selection = (step > 0 ? rows.first : rows.last)?.id
            return .handled
        }
        selection = rows[min(rows.count - 1, max(0, current + step))].id
        return .handled
    }

    private func runSelected() {
        guard let row = visible.first(where: { $0.id == selection }) else { return }
        run(row)
    }

    private func run(_ row: CommandMatch) {
        guard enabled(row) else { announce(explanation(row)); return }
        history?.remember(row.command, query: query)
        if let command = row.command {
            execute(command)
        } else if let item = row.destination {
            close()
            if !item.perform() { announce("This result is no longer available.") }
        }
    }

    private func details(_ command: EditorCommand) -> String {
        var parts = [location(command)]
        if history?.personal.contains(command.rawValue) == true { parts.append("Pinned on this Mac") }
        if history?.additions.contains(command.rawValue) == true { parts.append("Pinned in project") }
        if history?.recent.contains(command.rawValue) == true { parts.append("Recent") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
