import SwiftUI

struct NamedRangeNameSheet: View {
    let frames: Range<Int>
    let rate: Double
    let renaming: Bool
    let apply: (String) -> Bool
    var close: (() -> Void)?
    @State var name: String
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @AccessibilityFocusState private var accessibilityFocused: Bool

    static let saveScope = "Save Named Range"
    static let renameScope = "Rename Range"
    static let shortcutTargets: Set<ShortcutTarget> = Set([saveScope, renameScope].flatMap { scope in
        [
            ShortcutTarget(kind: "control", context: scope, name: "namedRange.name", action: "Focus", label: "Range name"),
            ShortcutTarget(kind: "control", context: scope, name: "namedRange.cancel", action: "Activate", label: "Cancel"),
            ShortcutTarget(kind: "control", context: scope, name: "namedRange.apply", action: "Activate", label: scope == saveScope ? "Save" : "Apply")
        ]
    })

    // Save and Rename share a form but have separate shortcut scopes and commit button
    // labels.
    private var scope: String { renaming ? Self.renameScope : Self.saveScope }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(scope).font(.headline).accessibilityAddTraits(.isHeader)
            let start = EditorTime.string(frame: frames.lowerBound, rate: rate)
            let finish = EditorTime.string(frame: frames.upperBound, rate: rate)
            Text("\(start) – \(finish)").monospacedDigit().foregroundStyle(.secondary)
                .accessibilityLabel("Start \(EditorTime.spoken(frames.lowerBound, rate: rate, units: "seconds")), finish \(EditorTime.spoken(frames.upperBound, rate: rate, units: "seconds"))")
            TextField("Range name", text: $name)
                .accessibilityIdentifier("namedRange.name").focused($focused).accessibilityFocused($accessibilityFocused)
            HStack {
                Spacer()
                Button("Cancel", action: finishEditing).keyboardShortcut(.cancelAction).accessibilityIdentifier("namedRange.cancel")
                Button(renaming ? "Apply" : "Save") {
                    if apply(name) { finishEditing() }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction).accessibilityIdentifier("namedRange.apply")
            }
        }
        .padding(20).frame(width: 360).shortcutScope(scope)
        .onAppear { focused = true; accessibilityFocused = true }
    }

    private func finishEditing() {
        if let close { close() } else { dismiss() }
    }
}
