import SwiftUI

/// These actions call the editor's existing command handlers. Show the
/// first assigned, usable key from the current layout. This also handles
/// unbound commands without advertising a shortcut that won't work.
struct EmptyEditorActions: View {
    @MainActor enum Context {
        case waveform(EditorSession)
        case project(TimelineSession)

        var commands: [EditorCommand] {
            switch self {
            case .waveform(let editor):
                editor.canPerform(.paste) ? [.record, .openDocument, .paste] : [.record, .openDocument]
            case .project: [.importCreate, .addMonoTrack, .addStereoTrack]
            }
        }

        var title: String {
            switch self {
            case .waveform: "Empty sound"
            case .project: "Drop audio here or add a track"
            }
        }

        func canPerform(_ command: EditorCommand) -> Bool {
            switch self {
            case .waveform(let editor):
                return !editor.isBusy && (command == .openDocument || editor.canPerform(command))
            case .project(let timeline):
                return timeline.editingAvailable && timeline.canPerform(command)
            }
        }

        func perform(_ command: EditorCommand) {
            guard canPerform(command) else { return }
            switch self {
            case .waveform(let editor):
                // Focus the plot before the clicked button disappears.
                // A modal recorder can then return to the same editor.
                let window = editor.analysisDocument?.windowControllers.first(where: { $0.window?.isKeyWindow == true })?.window
                _ = (window as? DocumentWindow)?.focusAudioEditor()
                editor.perform(command)
            case .project(let timeline):
                // Adding a track already requests focus on its new lane.
                timeline.perform(command)
            }
        }
    }

    let context: Context
    var shortcuts: ShortcutStore = .shared

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 10) {
                Text(context.title).font(.headline)
                actions
            }.fixedSize(horizontal: false, vertical: true)
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 6)
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons }.fixedSize()
            VStack(spacing: 4) { buttons }.fixedSize()
        }
    }

    @ViewBuilder private var buttons: some View {
        ForEach(context.commands, id: \.self) { command in
            let key = shortcuts.availableShortcuts(for: command).first
            Button { context.perform(command) } label: {
                HStack(spacing: 6) {
                    Text(Self.label(for: command))
                    if let key { Text(key.displayLabel).foregroundStyle(.secondary).monospacedDigit() }
                }
            }
            .disabled(!context.canPerform(command))
            .accessibilityIdentifier(Self.identifier(for: command))
            .accessibilityLabel(Self.label(for: command))
            .accessibilityHint(key?.spokenLabel ?? "")
            .helpTag(command.helpTagText)
        }
    }

    static func identifier(for command: EditorCommand) -> String { "emptyEditor." + command.rawValue }
    static func label(for command: EditorCommand) -> String {
        switch command {
        case .importCreate: "Import Audio…"
        case .addMonoTrack: "Add Mono Track"
        case .addStereoTrack: "Add Stereo Track"
        default: command.title
        }
    }
}

/// Clear only the query that hid the rows. Preserve the selected item
/// where it is still present, the chosen sort order and other preferences.
struct EmptySearchResults: View {
    let message: String
    let identifier: String
    let scope: String
    var label = "Clear Search"
    let clear: () -> Void

    var body: some View {
        let control = ShortcutTarget(kind: "control", context: scope, name: identifier, action: "Activate")
        let key = ShortcutStore.shared.availableShortcuts(for: control).first
        VStack(spacing: 8) {
            Text(message).foregroundStyle(.secondary)
            Button(action: clear) {
                HStack {
                    Text(label)
                    if let key { Text(key.displayLabel).foregroundStyle(.secondary) }
                }
            }
            .accessibilityLabel(label).accessibilityHint(key?.spokenLabel ?? "")
            .accessibilityIdentifier(identifier)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Keep the clear action available beside a populated list as well as in
/// its empty state. A bound shortcut works before the last match disappears.
struct ClearListFilter: View {
    let identifier: String
    var label = "Clear Search"
    let clear: () -> Void

    var body: some View {
        Button(label, systemImage: "xmark.circle.fill", action: clear)
            .buttonStyle(.borderless).labelStyle(.iconOnly)
            .accessibilityIdentifier(identifier).helpTag(label)
    }
}
