import SwiftUI

struct MarkerSelectionSheet: View {
    let session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @State private var start: Int?
    @State private var finish: Int?

    static let scope = "Select Between Markers"
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("markerSelection.start", "Start marker"), ("markerSelection.finish", "Finish marker"),
        ("markerSelection.cancel", "Cancel"), ("markerSelection.apply", "Apply")
    ].map { ShortcutTarget(kind: "control", context: scope, name: $0.0, action: "Activate", label: $0.1) })

    init(session: EditorSession) {
        self.session = session
        let range = session.suggestedMarkerSelection
        _start = State(initialValue: range?.lowerBound)
        _finish = State(initialValue: range?.upperBound)
    }

    private var length: Int? {
        // Use the editor's range validation for the duration and the Apply state. The
        // markers may no longer describe a selectable range.
        guard let start, let finish, session.canSelectBetweenMarkers(start: start, finish: finish) else { return nil }
        return finish - start
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Self.scope).font(.headline).accessibilityAddTraits(.isHeader)
            Form {
                markers("Start marker", selection: $start).accessibilityIdentifier("markerSelection.start")
                markers("Finish marker", selection: $finish).accessibilityIdentifier("markerSelection.finish")
            }.pickerStyle(.menu)
            if let length {
                let time = EditorTime.string(frame: length, rate: session.clip.sampleRate)
                Text("Duration \(time) · \(length.formatted()) frames").monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                Text("Choose a finish marker after the start marker.").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("markerSelection.cancel")
                Button("Apply") {
                    guard let start, let finish, session.selectBetweenMarkers(start: start, finish: finish) else { return }
                    dismiss()
                }.disabled(length == nil).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("markerSelection.apply")
            }
        }.padding(20).frame(width: 420).shortcutScope(Self.scope)
    }

    private func markers(_ title: String, selection: Binding<Int?>) -> some View {
        Picker(title, selection: selection) {
            Text("Choose a marker").tag(nil as Int?)
            ForEach(session.clip.cuePoints, id: \.frame) { marker in
                let time = EditorTime.string(frame: marker.frame, rate: session.clip.sampleRate)
                Text("\(marker.displayName ?? "Unnamed marker") · \(time) · frame \(marker.frame.formatted())")
                    .tag(Optional(marker.frame))
            }
        }
    }
}
