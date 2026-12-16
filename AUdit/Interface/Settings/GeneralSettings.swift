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
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?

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
            Section("Warnings") {
                Toggle("Warn before saving a layered sound as a mix", isOn: $warnLayers)
                    .accessibilityIdentifier(WarningPreference.layeredAudioSave.rawValue)
                let overridden = navigation?.project?.overrides(key: WarningPreference.layeredAudioSave.rawValue) == true
                Text(includesShortcuts ? "Applies on this Mac unless a project has its own choice." :
                        overridden ? "Set in this project." : "Inherited from AUdit Settings.")
                    .font(.callout).foregroundStyle(.secondary)
                if !warnLayers {
                    LabeledContent("Save mix warning is off") {
                        Button("Restore Save Mix Warning") {
                            warnLayers = true
                            speech.speak("Save mix warning restored")
                        }.accessibilityIdentifier("settingReview.warnMix")
                    }
                }
                if includesShortcuts {
                    Toggle("Warn about VoiceOver shortcut conflicts", isOn: Binding(get: {
                        shortcuts.warnAboutVoiceOverShortcuts
                    }, set: { shortcuts.warnAboutVoiceOverShortcuts = $0 }))
                    .accessibilityIdentifier(WarningPreference.voiceOverShortcut.rawValue)
                    if !shortcuts.warnAboutVoiceOverShortcuts {
                        LabeledContent("Shortcut warning is off on this Mac") {
                            Button("Restore Shortcut Warning") {
                                shortcuts.warnAboutVoiceOverShortcuts = true
                                speech.speak("Shortcut warning restored")
                            }.accessibilityIdentifier("settingReview.warnKeys")
                        }
                    }
                }
                LabeledContent(includesShortcuts ? "All warnings on this Mac" : "Save mix warning in this project") {
                    Button("Reset Warnings") {
                        if includesShortcuts { WarningPreference.reset(in: defaults, shortcuts: shortcuts) }
                        else { defaults.removeObject(forKey: "warnAboutLayeredAudioSave") }
                        restored = true
                        speech.speak("Warnings reset")
                    }.accessibilityIdentifier("settings.resetWarnings")
                }
                if restored { Text(includesShortcuts ? "Warnings reset." : "Using the AUdit warning setting.").foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
    }
}
