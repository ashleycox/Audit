import SwiftUI

struct TrackHeaderDisplay: DynamicProperty {
    @AppStorage("trackHeader.mute") var mute = true
    @AppStorage("trackHeader.solo") var solo = true
    @AppStorage("trackHeader.arm") var arm = true
    @AppStorage("trackHeader.settings") var settings = true
    @AppStorage("trackHeader.meter") var meter = true

    var hasButtons: Bool { mute || solo || arm || settings }
}

struct TrackHeaderControls: View {
    static let scope = "Track Header Controls"
    private static let options: [(key: String, name: String, value: KeyPath<TrackHeaderDisplay, Binding<Bool>>)] = [
        ("trackHeader.mute", "Mute", \.$mute),
        ("trackHeader.solo", "Solo", \.$solo),
        ("trackHeader.arm", "Arm for recording", \.$arm),
        ("trackHeader.settings", "Track Settings", \.$settings),
        ("trackHeader.meter", "Level meter", \.$meter)
    ]

    // Build shortcut targets from the same options used by the toggles so each preference has one
    // stable control identifier.
    static let shortcutTargets = Set((options.map { ($0.key, $0.name) } + [("trackHeader.done", "Done")]).map {
        ShortcutTarget(kind: "control", context: scope, name: $0.0, action: "Activate", label: $0.1)
    })

    @Environment(\.dismiss) private var dismiss
    private var display = TrackHeaderDisplay()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.scope).font(.headline).accessibilityAddTraits(.isHeader)
            Text("Choose which controls appear beside each track. Track Actions keeps the track commands available.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Self.options, id: \.key) { option in
                    Toggle(option.name, isOn: display[keyPath: option.value])
                        .toggleStyle(.checkbox)
                        .accessibilityIdentifier(option.key)
                        .helpTag("Show \(option.name) in expanded track headers.")
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("trackHeader.done")
            }
        }
        .padding(20)
        .frame(width: 340)
        .shortcutScope(Self.scope)
        .onExitCommand { dismiss() }
    }
}
