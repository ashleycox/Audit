import SwiftUI

/// Old project controls had their own assignable keys. Keep the actions on
/// the document even when AppKit places a toolbar item in the overflow menu.
/// These markers have no hit target, focus stop or accessibility element.
struct EditorControlShortcuts: View {
    let target: SelectionEndsTarget

    private static let moved: [(String, EditorCommand)] = [
        ("timeline.mixer", .toggleMixer), ("timeline.overview", .toggleProjectOverview),
        ("timeline.inspector", .toggleInspector), ("timeline.trackStatus", .showTrackStatus),
        ("envelope.toggle", .toggleAutomationLane), ("timeline.addDefaultTrack", .addDefaultTrack),
        ("timeline.linkMoves", .linkTrackMoves), ("timeline.unlinkMoves", .unlinkTrackMoves),
        ("Recheck Project Plug-ins", .checkProjectPlugins)
    ]

    var body: some View {
        Color.clear
            .shortcutAction(control("editTarget.details", in: scope, title: "Document Details")) {
                target.showDocumentDetails()
            }
            .background {
                if case .project = target {
                    ForEach(Self.moved, id: \.0) { id, command in
                        Color.clear.shortcutAction(control(id, in: "Multitrack", title: command.title),
                                                   enabled: target.canPerform(command)) { target.perform(command) }
                    }
                    ForEach(EditorCommand.masterGainCommands, id: \.self) { command in
                        let label = String(Int(command.masterGainDB ?? 0)) + " dB"
                        Color.clear.shortcutAction(control(label, in: "Multitrack", title: command.title),
                                                   enabled: target.canPerform(command)) { target.perform(command) }
                    }
                }
            }
            .frame(width: 0, height: 0).accessibilityHidden(true)
    }

    private var scope: String {
        if case .waveform = target { return "Waveform" }
        return "Multitrack"
    }

    private func control(_ name: String, in scope: String, title: String) -> ShortcutTarget {
        .init(kind: "control", context: scope, name: name, action: "Activate", label: title)
    }
}
