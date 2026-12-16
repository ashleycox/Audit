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
        if let current { current.showWindow(nil); current.window?.makeKey(); return true }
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
        let content = CommandPaletteView(commands: menus.paletteCommands,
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
            })
        let defaults = (owner?.windowController?.document as? NSDocument)?.activeTimeline?.defaults ?? .standard
        let window = NSPanel(contentViewController: ShortcutSurface.hosting(content.defaultAppStorage(defaults)))
        window.styleMask = [.titled, .closable, .resizable, .utilityWindow]
        window.title = "Run Command"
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

    static let targets = Set([
        ("search", "Search commands", "Focus"), ("results", "Matching commands", "Focus"),
        ("pin", "Pin or Unpin", "Activate"), ("shortcut", "Shortcut…", "Activate"),
        ("help", "Help", "Activate"), ("run", "Run", "Activate"), ("explain", "Read Explanation", "Activate")
    ].map { ShortcutTarget(kind: "control", context: "Run Command", name: "commandPalette." + $0.0, action: $0.2, label: $0.1) })

    @AppStorage(CommandPalette.showUnavailableKey) private var showUnavailable = true
    @AppStorage(CommandPalette.showKeysKey) private var showShortcuts = true
    @AppStorage("commandPalettePinned") private var pinned = ""
    @State private var query = ""
    @State private var selected: EditorCommand?
    @FocusState private var searching: Bool
    @AccessibilityFocusState(for: .voiceOver) private var readingSearch: Bool

    // Save raw command values so labels can reflect current document state or change after a
    // menu rename.
    private var pins: Set<String> { Set(pinned.split(separator: ",").map(String.init)) }
    private var visible: [EditorCommand] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        let pins = pins
        return commands.filter { command in
            (showUnavailable || available(command)) && terms.allSatisfy { term in
                title(command).localizedStandardContains(String(term)) || command.helpTagText.localizedStandardContains(String(term))
            }
        }.sorted { left, right in
            let leftPinned = pins.contains(left.rawValue), rightPinned = pins.contains(right.rawValue)
            if leftPinned != rightPinned { return leftPinned }
            return title(left).localizedStandardCompare(title(right)) == .orderedAscending
        }
    }

    var body: some View {
        let rows = visible
        VStack(alignment: .leading, spacing: 12) {
            TextField("Search commands", text: $query).textFieldStyle(.roundedBorder).focused($searching)
                .accessibilityIdentifier("commandPalette.search")
                .accessibilityFocused($readingSearch)
                .helpTag("Search by command name or description. Use the arrow keys to select a match and Return to run it.")
                .onKeyPress(.downArrow) { moveSelection(in: rows, by: 1) }
                .onKeyPress(.upArrow) { moveSelection(in: rows, by: -1) }
                .onSubmit(runSelected)
            ScrollViewReader { proxy in
                List(rows, selection: $selected) { command in
                    HStack {
                        if pins.contains(command.rawValue) { Image(systemName: "pin").accessibilityLabel("Pinned") }
                        Text(title(command))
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
                Button(selected.map { pins.contains($0.rawValue) } == true ? "Unpin" : "Pin", action: togglePin)
                    .accessibilityIdentifier("commandPalette.pin").disabled(selected == nil)
                    .helpTag("Put the selected command at the top of matching results.")
                Button("Shortcut…") {
                    guard let selected else { return }
                    close()
                    ShortcutPreferences.reveal(ShortcutTarget(selected))
                }.accessibilityIdentifier("commandPalette.shortcut").disabled(selected == nil)
                Button("Help") {
                    guard let selected else { return }
                    NSHelpManager.shared.find(selected.title.replacing("…", with: ""), inBook: "com.tbmw.audit.help")
                }.accessibilityIdentifier("commandPalette.help").disabled(selected == nil)
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Run", action: runSelected).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("commandPalette.run").disabled(selected.map(available) != true)
                    .helpTag("Run the selected command in the window you opened this list from.")
            }
        }.padding(16).frame(minWidth: 410, minHeight: 310)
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
        execute(selected)
    }

    private func togglePin() {
        guard let selected else { return }
        var pins = pins
        if !pins.insert(selected.rawValue).inserted { pins.remove(selected.rawValue) }
        pinned = pins.sorted().joined(separator: ",")
    }
}
