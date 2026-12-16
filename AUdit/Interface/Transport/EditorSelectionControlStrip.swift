import SwiftUI

extension SelectionEndsTarget {
    func windowControlIsVisible(_ command: EditorCommand) -> Bool {
        switch command {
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

struct EditorSelectionControlStrip: View {
    let target: SelectionEndsTarget
    @AppStorage("showSelectionControls") private var visible = true
    private let display = EditorDisplay()

    var body: some View {
        if visible {
            VStack(spacing: 0) {
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { buttons(showLabels: true) }.fixedSize()
                    HStack(spacing: 6) { buttons(showLabels: false) }.fixedSize()
                }
                .controlSize(display.controlSize)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Selection controls")
                .accessibilityIdentifier("editor.selectionControls")
            }
        }
    }

    @ViewBuilder private func buttons(showLabels: Bool) -> some View {
        EditTargetButton(target: target, expanded: showLabels)
        button(.playSelection, symbol: "play.rectangle", showLabel: showLabels)
        button(.previewCut, symbol: "scissors", showLabel: showLabels)
        button(.selectionEnds, symbol: "selection.pin.in.out", showLabel: showLabels)
        button(.compareEdit, symbol: "rectangle.split.2x1", showLabel: showLabels)
        button(.readLength, symbol: "ruler", showLabel: showLabels)
        if case .waveform(let session) = target {
            Toggle(isOn: Binding(get: { session.navigation.isPreviewRangeToolActive },
                                 set: { _ in target.perform(.togglePreviewRangeTool) })) {
                Label("Draw Preview Range", systemImage: "rectangle.dashed")
                    .labelStyle(EditorTransportLabel(showTitle: showLabels))
            }
            .toggleStyle(.button)
            .disabled(!target.canPerform(.togglePreviewRangeTool))
            .helpTag("Drag across the waveform to set the separate preview range.")
            .accessibilityIdentifier(EditorCommand.togglePreviewRangeTool.rawValue)
        }
    }

    // Use the target's command state to keep the same availability for waveform and timeline
    // controls. The stable command identifier also makes the control discoverable by
    // Keyboard Shortcuts.
    private func button(_ command: EditorCommand, symbol: String, showLabel: Bool) -> some View {
        Button(command.title, systemImage: symbol) { target.perform(command) }
            .labelStyle(EditorTransportLabel(showTitle: showLabel))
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
