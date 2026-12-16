import AppKit
import SwiftUI

@MainActor
final class CommandPalette: NSWindowController, NSWindowDelegate {
    static let showUnavailableKey = "commandPaletteShowUnavailable"
    static let showKeysKey = "commandPaletteShowShortcuts"
    private static var current: CommandPalette?
    private weak var originWindow: NSWindow?
    private weak var previousFocus: NSResponder?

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
        previousFocus = owner?.firstResponder
        let document = owner?.windowController?.document as? NSDocument
        let project = document?.activeTimeline?.preferences
        let commands = menus.paletteCommands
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
            }, history: CommandHistory(application: project?.local ?? .standard, project: project),
            location: { locations[$0] ?? "" }, target: { [weak document, weak owner] command in
                if owner?.firstResponder is NSTextView { return "Text field" }
                if let timeline = document?.activeTimeline {
                    let tracks = timeline.project.tracks.filter { timeline.selectedTracks.contains($0.id) }
                    if [.cutAllTracks, .deleteAllTracks, .previewCutAllTracks, .measureCutAllTracks].contains(command) { return "All tracks" }
                    let name = tracks.count == 1 ? tracks[0].name : "\(tracks.count) selected tracks"
                    return document.map { $0.displayName + " · " + name } ?? name
                }
                return document?.displayName ?? "AUdit"
            })
        let defaults = (owner?.windowController?.document as? NSDocument)?.activeTimeline?.defaults ?? .standard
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
        if let owner, owner.isVisible {
            owner.makeKey()
            if let previousFocus { owner.makeFirstResponder(previousFocus) }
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
        if let previousFocus { owner.makeFirstResponder(previousFocus) }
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

    static let targets = Set([
        ("search", "Search commands", "Focus"), ("results", "Matching commands", "Focus"),
        ("projectPin", "Pin or unpin in project", "Activate"), ("recent", "Recent searches", "Activate"),
        ("pin", "Pin or Unpin", "Activate"), ("shortcut", "Shortcut…", "Activate"),
        ("help", "Help", "Activate"), ("run", "Run", "Activate"), ("explain", "Read Explanation", "Activate")
    ].map { ShortcutTarget(kind: "control", context: "Run Command", name: "commandPalette." + $0.0, action: $0.2, label: $0.1) })

    @AppStorage(CommandPalette.showUnavailableKey) private var showUnavailable = true
    @AppStorage(CommandPalette.showKeysKey) private var showShortcuts = true
    @State private var query = ""
    @State private var selected: EditorCommand?
    @FocusState private var searching: Bool
    @AccessibilityFocusState(for: .voiceOver) private var readingSearch: Bool

    // Save raw command values so labels can reflect current document state or change after a
    // menu rename.
    private var pins: Set<String> { history?.pinned ?? [] }
    private var visible: [EditorCommand] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        let pins = pins
        return commands.filter { command in
            (showUnavailable || available(command)) && command.matchesSearch(terms, title: title(command), menu: location(command))
        }.sorted { left, right in
            let leftPinned = pins.contains(left.rawValue), rightPinned = pins.contains(right.rawValue)
            if leftPinned != rightPinned { return leftPinned }
            let first = history?.recent.firstIndex(of: left.rawValue) ?? Int.max
            let second = history?.recent.firstIndex(of: right.rawValue) ?? Int.max
            if first != second { return first < second }
            let order = location(left).localizedStandardCompare(location(right))
            if order != .orderedSame { return order == .orderedAscending }
            return title(left).localizedStandardCompare(title(right)) == .orderedAscending
        }
    }

    var body: some View {
        let rows = visible
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Search commands", text: $query).textFieldStyle(.roundedBorder).focused($searching)
                    .accessibilityIdentifier("commandPalette.search")
                    .accessibilityFocused($readingSearch)
                    .helpTag("Search by command name or description. Use the arrow keys to select a match and Return to run it.")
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
            ScrollViewReader { proxy in
                List(rows, selection: $selected) { command in
                    HStack {
                        if pins.contains(command.rawValue) { Image(systemName: "pin").accessibilityLabel("Pinned") }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title(command)).lineLimit(2)
                            let detail = details(command)
                            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if showShortcuts {
                            Text(ShortcutStore.shared.availableShortcuts(for: command).map(\.displayLabel).joined(separator: ", "))
                                .foregroundStyle(.secondary)
                        }
                        if !available(command) { Text("Unavailable").foregroundStyle(.secondary) }
                    }.tag(command).accessibilityIdentifier("commandPalette.command." + command.rawValue)
                        .helpTag(command.helpTagText)
                }.accessibilityLabel("Matching commands").accessibilityIdentifier("commandPalette.results")
                    .helpTag("Browse matching commands. Choose Run to invoke the selected command.")
                    .onChange(of: selected) { _, choice in
                        if let choice { proxy.scrollTo(choice) }
                    }
            }
            if rows.isEmpty { Text("No matching commands").foregroundStyle(.secondary) }
            if let selected {
                if !target(selected).isEmpty {
                    Text(target(selected)).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                }
                if available(selected) { Text(selected.helpTagText).fixedSize(horizontal: false, vertical: true) }
            }
            if let selected, !available(selected) {
                HStack(alignment: .top) {
                    Text(reason(selected) ?? selected.helpTagText).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Read Explanation", systemImage: "speaker.wave.2") { explain(selected) }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("commandPalette.explain")
                        .helpTag("Read how to enable this command with VoiceOver.")
                }
            }
            HStack {
                if let history {
                    Button(selected.map { history.personal.contains($0.rawValue) } == true ? "Unpin" : "Pin") {
                        if let selected { history.toggle(selected, inProject: false) }
                    }.accessibilityIdentifier("commandPalette.pin").disabled(selected == nil)
                        .helpTag("Keep this command at the top of results on this Mac.")
                    if history.isProject {
                        Button(selected.map { history.additions.contains($0.rawValue) } == true ? "Unpin in Project" : "Pin in Project") {
                            if let selected { history.toggle(selected, inProject: true) }
                        }.accessibilityIdentifier("commandPalette.projectPin").disabled(selected == nil)
                    }
                }
                Button("Shortcut…") {
                    guard let selected else { return }
                    close()
                    ShortcutPreferences.reveal(ShortcutTarget(selected))
                }.accessibilityIdentifier("commandPalette.shortcut").disabled(selected == nil)
                Button("Help") {
                    guard let selected else { return }
                    HelpDestination.open([selected.helpTopic(menu: location(selected))], fallback: title(selected))
                }.accessibilityIdentifier("commandPalette.help").disabled(selected == nil)
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Run", action: runSelected).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("commandPalette.run").disabled(selected.map(available) != true)
                    .helpTag("Run the selected command in the window you opened this list from.")
            }
        }.padding(16).frame(minWidth: history?.isProject == true ? 540 : 450, idealWidth: 580, minHeight: 340, idealHeight: 440)
            .shortcutScope("Run Command")
            .onAppear { selected = rows.first(where: available) ?? rows.first; searching = true; readingSearch = true }
            .onChange(of: rows) { _, new in
                if selected.map(new.contains) != true { selected = new.first(where: available) ?? new.first }
            }
    }

    private func moveSelection(in rows: [EditorCommand], by step: Int) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        guard let selected, let current = rows.firstIndex(of: selected) else {
            selected = step > 0 ? rows.first : rows.last
            return .handled
        }
        self.selected = rows[min(rows.count - 1, max(0, current + step))]
        return .handled
    }

    private func explain(_ command: EditorCommand) {
        guard !available(command) else { return }
        announce(reason(command) ?? command.helpTagText)
    }

    private func runSelected() {
        guard let selected else { return }
        guard available(selected) else { explain(selected); return }
        history?.remember(selected, query: query)
        execute(selected)
    }

    private func details(_ command: EditorCommand) -> String {
        var parts = [location(command)]
        if history?.personal.contains(command.rawValue) == true { parts.append("Pinned on this Mac") }
        if history?.additions.contains(command.rawValue) == true { parts.append("Pinned in project") }
        if history?.recent.contains(command.rawValue) == true { parts.append("Recent") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
