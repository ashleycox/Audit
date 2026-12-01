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
        button(.playSelection, symbol: "play.rectangle", showLabel: showLabels)
        button(.previewCut, symbol: "scissors", showLabel: showLabels)
        button(.selectionEnds, symbol: "selection.pin.in.out", showLabel: showLabels)
        button(.compareEdit, symbol: "rectangle.split.2x1", showLabel: showLabels)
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
