import SwiftUI

/// Both document types use their existing File menu actions. There is no
/// additional template step and no implicit change to the launch preference.
struct NewDocumentView: View {
    private static let title = "New Document"
    private static let windowID = NSUserInterfaceItemIdentifier("AUdit.Surface." + title)

    @MainActor private enum Control: String, CaseIterable {
        case sound, project, open, cancel

        var command: EditorCommand? {
            switch self {
            case .sound: .newSound
            case .project: .newProject
            case .open: .openDocument
            case .cancel: nil
            }
        }
        var label: String { command?.title ?? "Cancel" }
        var identifier: String { "newDocument." + rawValue }
        var target: ShortcutTarget {
            ShortcutTarget(kind: "control", context: NewDocumentView.title, name: identifier, action: "Activate", label: label)
        }
    }

    static let targets = Set(Control.allCases.map(\.target))

    /// The chooser is modeless. Re-read the actual formats when returning
    /// from Settings, without decoding the template library on every redraw.
    struct Formats {
        let sound: String
        let project: String

        /// The document window describes its actual format, even after
        /// a change to defaults while an empty document remains open.
        static func waveform(_ clip: AudioClip) -> String {
            let channels = switch clip.channelCount {
            case 1: "Mono"
            case 2: "Stereo"
            default: "\(clip.channelCount)-channel"
            }
            return "\(channels) waveform · \(clip.sampleRate.formatted()) Hz"
        }

        init(in defaults: UserDefaults) {
            let clip = DocumentDefaults.emptySound(in: defaults)
            sound = Self.waveform(clip)

            if let template = DocumentDefaults.startingTemplate(in: defaults) {
                project = "Multitrack · \(template.sampleRate.formatted()) Hz · \(template.name)"
            } else {
                project = "Multitrack timeline · \(DocumentDefaults.emptyProjectRate(in: defaults).formatted()) Hz"
            }
        }
    }

    private let shortcuts: ShortcutStore
    private let perform: @MainActor (EditorCommand) -> Bool
    private let cancel: @MainActor () -> Void
    @State private var formats: Formats
    @FocusState private var focus: Control?

    static func window(shortcuts: ShortcutStore, perform: @escaping @MainActor (EditorCommand) -> Bool,
                       cancel: @escaping @MainActor () -> Void) -> NSWindow {
        let content = Self(shortcuts: shortcuts, perform: perform, cancel: cancel, formats: Formats(in: shortcuts.defaults))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(content.defaultAppStorage(shortcuts.defaults), sizing: []))
        window.styleMask = [.titled, .closable, .resizable]
        window.identifier = windowID
        window.title = title
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        // Installing a hosting controller replaces the content rect with
        // the hosted view's initial size. Size the window afterwards.
        window.contentMinSize = NSSize(width: 390, height: 236)
        window.contentMaxSize = NSSize(width: 740, height: 282)
        window.setContentSize(NSSize(width: 460, height: 244))
        return window
    }

    var body: some View {
        VStack(spacing: 12) {
            row(.sound, image: "waveform", detail: formats.sound)
            row(.project, image: "rectangle.3.group", detail: formats.project)
            HStack {
                Button { activate(.open) } label: {
                    HStack(spacing: 8) {
                        Text(Control.open.label)
                        keyLabel(.open)
                    }
                }
                .accessibilityIdentifier(Control.open.identifier)
                .accessibilityLabel(Control.open.label)
                .accessibilityHint(key(.open)?.spokenLabel ?? "")
                .focused($focus, equals: .open)
                Spacer()
                Button(Control.cancel.label) { cancel() }
                    .accessibilityIdentifier(Control.cancel.identifier)
                    .focused($focus, equals: .cancel)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .onAppear { focus = .sound }
        .onMoveCommand { direction in
            let order = Control.allCases
            let current = focus.flatMap(order.firstIndex) ?? 0
            switch direction {
            case .up, .left: focus = order[max(0, current - 1)]
            case .down, .right: focus = order[min(order.count - 1, current + 1)]
            @unknown default: break
            }
        }
        .onKeyPress(.return) {
            guard let focus else { return .ignored }
            activate(focus)
            return .handled
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            if (notification.object as? NSWindow)?.identifier == Self.windowID {
                formats = Formats(in: shortcuts.defaults)
            }
        }
    }

    private func row(_ control: Control, image: String, detail: String) -> some View {
        Button { activate(control) } label: {
            // Let the native button fill its row before measuring the
            // template name. Otherwise AppKit reduces the button's insets
            // when that name wraps, moving the two icons out of alignment.
            Color.clear.overlay {
                HStack(spacing: 14) {
                    Image(systemName: image)
                        .font(.system(size: 25))
                        .frame(width: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(control.label).font(.headline)
                        Text(detail).foregroundStyle(.primary.opacity(0.8))
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    keyLabel(control)
                }
                .padding(.horizontal, 10)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 12))
        .accessibilityIdentifier(control.identifier)
        .accessibilityLabel(control.label)
        .accessibilityValue(detail)
        .accessibilityHint(key(control)?.spokenLabel ?? "")
        .focused($focus, equals: control)
        .helpTag(detail)
    }

    /// A window-specific binding takes priority over a generic one. Held
    /// keys need an editor responder, so do not advertise them here.
    private func key(_ control: Control) -> ShortcutChord? {
        let bindings = shortcuts.availableShortcuts(for: control.target) +
            (control.command.map { shortcuts.availableShortcuts(for: $0) } ?? [])
        return bindings.first { $0.heldKey == nil }
    }

    @ViewBuilder private func keyLabel(_ control: Control) -> some View {
        if let key = key(control) {
            Text(key.displayLabel).monospacedDigit().foregroundStyle(.primary.opacity(0.8)).fixedSize()
        }
    }

    private func activate(_ control: Control) {
        if let command = control.command { _ = perform(command) } else { cancel() }
    }
}
