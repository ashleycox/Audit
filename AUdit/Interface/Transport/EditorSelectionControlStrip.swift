import SwiftUI

extension SelectionEndsTarget {
    func windowControlIsVisible(_ command: EditorCommand) -> Bool {
        switch command {
        case .toggleInspector:
            return panels.inspector != .closed
        case .toggleSelectionControls:
            return defaults.object(forKey: "showSelectionControls") as? Bool ?? true
        case .toggleTransportControls:
            if case .waveform = self, defaults.string(forKey: "transportLayout") == "hidden" { return false }
            return defaults.object(forKey: "showEditorTransport") as? Bool ?? true
        default:
            return false
        }
    }

    func toggleWindowControl(_ command: EditorCommand) {
        let show = !windowControlIsVisible(command)
        switch command {
        case .restoreVisibleControls:
            WaveformWindowLayout.restoreControls(in: defaults)
            if case .project(let timeline) = self {
                timeline.trackHeadersVisible = true
                timeline.panels.overview = true
            }
        case .toggleSelectionControls:
            defaults.set(show, forKey: "showSelectionControls")
        case .toggleTransportControls:
            if show, case .waveform = self, defaults.string(forKey: "transportLayout") == "hidden" {
                defaults.set("bottom", forKey: "transportLayout")
            }
            defaults.set(show, forKey: "showEditorTransport")
        default:
            break
        }
    }

    var targetDescription: String {
        switch self {
        case .waveform(let session): session.channelSummary
        case .project(let session): session.passageTargetSummary
        }
    }
}

/// The two selection auditions are part of playback. The selection clocks
/// and the mark buttons stay in place when these shortcuts are hidden.
struct SelectionAuditionButtons: View {
    let target: SelectionEndsTarget
    var grouped = false
    @AppStorage("showSelectionControls") private var visible = true

    private var previewEditor: EditorSession? {
        guard case .waveform(let session) = target, session.navigation.isPreviewRangeToolActive else { return nil }
        return session
    }

    var body: some View {
        // A named, empty HStack still creates a zero-sized VoiceOver
        // group. The active preview tool remains reachable even without
        // a selection, including when selection playback is turned off.
        if grouped {
            HStack(spacing: 4) { buttons }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Selection playback")
                .accessibilityIdentifier("editor.selectionControls")
                .accessibilityHidden((!visible || target.selection.isEmpty) && previewEditor == nil)
        } else {
            buttons
        }
    }

    @ViewBuilder private var buttons: some View {
        if visible && !target.selection.isEmpty {
            button(.playSelection, symbol: "play.rectangle")
            button(.previewCut, symbol: "scissors")
        }
        if let session = previewEditor {
            // A pointer tool needs a visible, immediate way back to selecting.
            Toggle(isOn: Binding(get: { session.navigation.isPreviewRangeToolActive },
                                 set: { _ in target.perform(.togglePreviewRangeTool) })) {
                Label("Draw Preview Range", systemImage: "rectangle.dashed")
            }
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            .disabled(!target.canPerform(.togglePreviewRangeTool))
            .helpTag("Return to selecting audio with the pointer.")
            .accessibilityIdentifier(EditorCommand.togglePreviewRangeTool.rawValue)
        }
    }

    private func button(_ command: EditorCommand, symbol: String) -> some View {
        Button(command.title, systemImage: symbol) { target.perform(command) }
            .labelStyle(.iconOnly)
            .disabled(!target.canPerform(command))
            .helpTag(command.helpTagText)
            .accessibilityIdentifier(command.rawValue)
    }
}

enum EditorTransportLayout { case single, double, adaptive }

/// Both editors use exactly the same reading and tab order. Wrapping only
/// changes line breaks. Record keeps each document's own arm/finish semantics.
struct EditorTransportButtons<Recording: View>: View {
    let target: SelectionEndsTarget
    let layout: EditorTransportLayout
    let showsLabels: Bool
    let compact: Bool
    @ViewBuilder let record: () -> Recording

    var body: some View {
        switch layout {
        case .single: single
        case .double: double
        case .adaptive:
            ViewThatFits(in: .horizontal) {
                single.fixedSize()
                double.fixedSize()
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) { leading }
                    HStack(spacing: 4) { trailing }
                    record()
                }.fixedSize()
                // Keep the narrow right-side transport usable at large type.
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) { wind(.rewind); play }
                    HStack(spacing: 4) { stop; wind(.fastForward) }
                    HStack(spacing: 4) { mark(.markStart); mark(.markFinish) }
                    record()
                }
            }
        }
    }

    private var single: some View {
        HStack(spacing: 4) { leading; trailing; record() }
    }

    private var double: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) { leading }
            HStack(spacing: 4) { trailing; record() }
        }
    }

    @ViewBuilder private var leading: some View {
        wind(.rewind)
        play
        stop
    }

    @ViewBuilder private var trailing: some View {
        wind(.fastForward)
        mark(.markStart)
        mark(.markFinish)
    }

    private var status: String {
        switch target {
        case .waveform(let editor): editor.transportLabel
        case .project(let project): project.status
        }
    }

    private var play: some View {
        // Status drives observation while the transport clock also covers
        // named-range auditions, winding, and playback preparation.
        let playing: Bool
        switch target {
        case .waveform(let editor): playing = editor.pictureSpeed != 0
        case .project(let project): playing = project.playing || project.status == "Preparing playback"
        }
        return button(.playPause, title: playing ? "Pause" : "Play", symbol: playing ? "pause.fill" : "play.fill")
    }

    private var stop: some View { button(.stop, title: "Stop", symbol: "stop.fill") }

    private func button(_ command: EditorCommand, title: String, symbol: String) -> some View {
        // Preserve the different identifiers used in existing shortcut presets.
        let identifier: String
        switch target {
        case .project: identifier = command.title
        case .waveform: identifier = command == .playPause ? "play.fill" : symbol
        }
        return Button(title, systemImage: symbol) { target.perform(command) }
            .labelStyle(EditorTransportLabel(showTitle: showsLabels))
            .accessibilityLabel(command.title)
            .accessibilityIdentifier(identifier)
            .accessibilityInputLabels(command == .playPause ? ["Play or Pause", "Play", "Pause"] : [command.title])
            .helpTag(command.helpTagText)
            .disabled(!target.canPerform(command))
    }

    private func mark(_ command: EditorCommand) -> some View {
        let label = command == .markStart ? "Start" : "Finish"
        let glyph = command == .markStart ? "[" : "]"
        return Button { target.perform(command) } label: {
            HStack(spacing: 4) {
                Text(glyph).font(.body.monospaced())
                if showsLabels { Text(compact ? label : "Set " + label) }
            }
        }
        .accessibilityLabel(command.title)
        .accessibilityIdentifier(command.title)
        .helpTag(command.helpTagText)
        .disabled(!target.canPerform(command))
    }

    /// A paused wind needs the actual mouse/key event to support release.
    @ViewBuilder private func wind(_ command: EditorCommand) -> some View {
        switch target {
        case .waveform(let editor):
            WindingButton(command, paused: status == "Paused", winding: editor.pausedWinding, showsTitle: showsLabels,
                          perform: { editor.perform(command, inputEvent: $0) }).disabled(!editor.canPerform(command))
        case .project(let project):
            WindingButton(command, paused: status == "Paused", winding: project.pausedWinding, showsTitle: showsLabels,
                          perform: { project.perform(command, at: nil, inputEvent: $0) }).disabled(!project.canPerform(command))
        }
    }
}

/// Extra controls belong to their own document. The transport occupies the
/// same place and uses the same order regardless of the number of tracks.
struct EditorTransportBar<Buttons: View, Options: View>: View {
    let target: SelectionEndsTarget
    let compact: Bool
    @ViewBuilder let buttons: () -> Buttons
    @ViewBuilder let options: () -> Options

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                buttons().fixedSize()
                auditions
                Spacer(minLength: 0)
                options()
            }
            VStack(alignment: .leading, spacing: 4) {
                buttons()
                HStack(spacing: 8) {
                    auditions
                    Spacer(minLength: 0)
                    options()
                }
            }
        }
        .controlSize(compact ? .small : .regular)
        .padding(.horizontal, 10).padding(.vertical, compact ? 4 : 7)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Transport controls")
        .accessibilityIdentifier("editor.transportControls")
    }

    private var auditions: some View {
        SelectionAuditionButtons(target: target, grouped: true)
    }
}
