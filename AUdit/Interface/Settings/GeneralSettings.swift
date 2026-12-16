import SwiftUI

struct GeneralSettings: View {
    let defaults: UserDefaults
    let shortcuts: ShortcutStore
    var includesShortcuts = true
    @AppStorage("launchAction") private var launch = "sound"
    // Startup determines which document to open, while the initial focus preference
    // determines the first responder when a document window is shown.
    @AppStorage("initialEditorFocus") private var focus = "editor"
    @AppStorage("warnAboutLayeredAudioSave") private var warnLayers = true
    var speech = EditorSpeech()
    @State private var restored = false

    var body: some View {
        Form {
            SharedSetting("When opening AUdit without a document", pane: .general, key: "launchAction") {
                Picker("When opening AUdit without a document", selection: $launch) {
                    Text("New sound").tag("sound")
                    Text("New project").tag("project")
                    Text("Open a file").tag("open")
                    Text("No document").tag("none")
                }
            }
            Picker("Initial keyboard focus", selection: $focus) {
                Text("Editor").tag("editor")
                Text("First available control").tag("first")
            }
            Toggle("Warn before saving a layered sound as a mix", isOn: $warnLayers)
            if includesShortcuts {
                Toggle("Warn about VoiceOver shortcut conflicts", isOn: Binding(get: {
                    shortcuts.warnAboutVoiceOverShortcuts
                }, set: { shortcuts.warnAboutVoiceOverShortcuts = $0 }))
            }
            LabeledContent("Warnings") {
                Button("Reset Warnings") {
                    if includesShortcuts { WarningPreference.reset(in: defaults, shortcuts: shortcuts) }
                    else { defaults.removeObject(forKey: "warnAboutLayeredAudioSave") }
                    restored = true
                    speech.speak("Warnings reset")
                }
                .accessibilityIdentifier("settings.resetWarnings")
            }
            Text(restored ? "Warnings reset." : "Show warnings you previously chose to skip.")
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}
