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
            case .project: [.importCreate, .record, .addMonoTrack, .addStereoTrack]
            }
        }

        var title: String {
            switch self {
            case .waveform: "Empty sound"
            case .project: "Empty project"
            }
        }

        func canPerform(_ command: EditorCommand) -> Bool {
            switch self {
            case .waveform(let editor):
                if command == .addMonoTrack || command == .addStereoTrack {
                    return sound?.canPerformTrackCommand(command) == true
                }
                return !editor.isBusy && (command == .openDocument || editor.canPerform(command))
            case .project(let timeline):
                return timeline.editingAvailable && timeline.canPerform(command)
            }
        }

        // A track belongs to the sound that displayed the menu even if
        // another window has since become key or this view was replaced.
        var sound: SoundDocument? {
            guard case .waveform(let editor) = self,
                  let document = editor.analysisDocument as? SoundDocument,
                  document.session === editor else { return nil }
            return document
        }

        func perform(_ command: EditorCommand) {
            guard canPerform(command) else { return }
            switch self {
            case .waveform(let editor):
                // Focus the plot before the clicked button disappears.
                // A modal recorder can then return to the same editor.
                let window = editor.analysisDocument?.windowControllers.first(where: { $0.window?.isKeyWindow == true })?.window
                _ = (window as? DocumentWindow)?.focusAudioEditor()
                if command == .addMonoTrack || command == .addStereoTrack {
                    sound?.performTrackCommand(command)
                } else {
                    editor.perform(command)
                }
            case .project(let timeline):
                // Adding a track already requests focus on its new lane.
                timeline.perform(command)
            }
        }
    }

    let context: Context
    var shortcuts: ShortcutStore = .shared

    @AppStorage(HelpTags.preference) private var showHelp = true

    var body: some View {
        // Both empty documents offer a short set of actions. Keep those
        // actions usable when an inspector leaves little vertical space.
        ViewThatFits(in: .vertical) {
            VStack(spacing: 12) {
                Text(context.title).font(.title3).fontWeight(.semibold)
                    .accessibilityHidden(true)
                if case .project = context {
                    Text("Drop audio here to add tracks.").foregroundStyle(.secondary)
                }
                actions
            }.fixedSize(horizontal: false, vertical: true)
            actions
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(context.title)
        .accessibilityIdentifier("editor.emptyActions")
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons(context.commands) }.fixedSize()
            if case .project = context {
                // Preserve each track command's shortcut and tab order in
                // narrow windows. Keep the two format choices together.
                VStack(spacing: 8) {
                    HStack(spacing: 8) { buttons([.importCreate, .record]) }
                    HStack(spacing: 8) { buttons([.addMonoTrack, .addStereoTrack]) }
                }.fixedSize()
            }
            VStack(spacing: 4) { buttons(context.commands) }.fixedSize()
        }
    }

    @ViewBuilder private func buttons(_ commands: [EditorCommand]) -> some View {
        ForEach(commands, id: \.self) { command in
            let key = shortcuts.availableShortcuts(for: command).first
            Button { context.perform(command) } label: {
                HStack(spacing: 8) {
                    Text(Self.label(for: command))
                    if let key {
                        Text(key.displayLabel).foregroundStyle(.secondary).monospacedDigit()
                            .accessibilityHidden(true)
                    }
                }
            }
            .disabled(!context.canPerform(command))
            .accessibilityIdentifier(Self.identifier(for: command))
            .accessibilityLabel(Self.label(for: command))
            // SwiftUI maps both help and accessibilityHint to AXHelp on
            // macOS. Supply one description rather than competing values.
            .help(hint(command, key: key?.spokenLabel))
        }
        if context.sound != nil {
            Menu("Add Track") {
                ForEach([EditorCommand.addMonoTrack, .addStereoTrack], id: \.self) { command in
                    Button(command.title) { context.perform(command) }
                        .disabled(!context.canPerform(command))
                }
            }
            .fixedSize()
            .disabled(!context.canPerform(.addMonoTrack) && !context.canPerform(.addStereoTrack))
            .accessibilityIdentifier("emptyEditor.addTrack")
            .helpTag("Add a mono or stereo track to this sound.")
        }
    }

    private func hint(_ command: EditorCommand, key: String?) -> String {
        let explanation: String
        if case .project(let session) = context, command == .record {
            explanation = session.recordButtonHelp
        } else {
            explanation = command == .paste ? "Paste audio into this sound." : command.helpTagText
        }
        let shortcut = key.map { "Shortcut " + $0 + "." }
        return [showHelp ? explanation : nil, shortcut].compactMap { $0 }.joined(separator: " ")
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
            .accessibilityIdentifier(identifier).hoverHelpTag(label)
    }
}
