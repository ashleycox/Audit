import SwiftUI

struct GeneralSettings: View {
    let defaults: UserDefaults
    let shortcuts: ShortcutStore
    var includesShortcuts = true
    @AppStorage(DocumentLaunchAction.key) private var launch = DocumentLaunchAction.choice
    // Startup determines which document to open, while the initial focus preference
    // determines the first responder when a document window is shown.
    @AppStorage("initialEditorFocus") private var focus = "editor"
    @AppStorage("warnAboutLayeredAudioSave") private var warnLayers = true
    @FocusState private var focusedWarning: WarningPreference?
    var speech = EditorSpeech()
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?

    @AppStorage("recoveryDelay") private var delay = 60

    var body: some View {
        Form {
            SharedSetting("When opening AUdit without a document", pane: .general, key: DocumentLaunchAction.key) {
                Picker("When opening AUdit without a document", selection: $launch) {
                    ForEach(DocumentLaunchAction.allCases, id: \.self) { Text($0.title).tag($0) }
                }.accessibilityIdentifier(DocumentLaunchAction.key)
            }
            Picker("Initial keyboard focus", selection: $focus) {
                Text("Editor").tag("editor")
                Text("First available control").tag("first")
            }.settingIdentifier("initialEditorFocus")
            Section("Warnings") {
                Toggle("Warn before saving a layered sound as a mix", isOn: $warnLayers)
                    .focused($focusedWarning, equals: .layeredAudioSave)
                    .settingIdentifier(WarningPreference.layeredAudioSave.rawValue)
                let overridden = navigation?.project?.overrides(key: WarningPreference.layeredAudioSave.rawValue) == true
                if !warnLayers {
                    Button("Restore Save Mix Warning") {
                        warnLayers = true
                        // The button disappears once its warning is back on.
                        focusedWarning = .layeredAudioSave
                        speech.speak("Save mix warning restored")
                    }.accessibilityIdentifier("settingReview.warnMix")
                }
                if includesShortcuts {
                    Toggle("Warn about VoiceOver shortcut conflicts", isOn: Binding(get: {
                        shortcuts.warnAboutVoiceOverShortcuts
                    }, set: { shortcuts.warnAboutVoiceOverShortcuts = $0 }))
                    .focused($focusedWarning, equals: .voiceOverShortcut)
                    .accessibilityIdentifier(WarningPreference.voiceOverShortcut.rawValue)
                    if !shortcuts.warnAboutVoiceOverShortcuts {
                        Button("Restore Shortcut Warning") {
                            shortcuts.warnAboutVoiceOverShortcuts = true
                            focusedWarning = .voiceOverShortcut
                            speech.speak("Shortcut warning restored")
                        }.accessibilityIdentifier("settingReview.warnKeys")
                    }
                }
                Button("Reset Warnings") {
                    // Restore focus to a switch that changed, since the reset
                    // button itself becomes unavailable on success.
                    let restoreFocus: WarningPreference = includesShortcuts && warnLayers ? .voiceOverShortcut : .layeredAudioSave
                    if let navigation {
                        navigation.reset(navigation.entries.filter { WarningPreference(rawValue: $0.key) != nil && navigation.changed($0) })
                    } else if includesShortcuts {
                        WarningPreference.reset(in: defaults, shortcuts: shortcuts)
                    } else {
                        defaults.removeObject(forKey: WarningPreference.layeredAudioSave.rawValue)
                    }
                    focusedWarning = restoreFocus
                    speech.speak(includesShortcuts ? "Warnings reset" : "Using the AUdit warning setting")
                }
                .accessibilityIdentifier("settings.resetWarnings")
                .disabled(includesShortcuts ? warnLayers && shortcuts.warnAboutVoiceOverShortcuts : !overridden)
                .helpTag(includesShortcuts ? "Restore both warnings on this Mac." : "Use the save mix warning setting from AUdit.")
            }
            Section("Recovery") {
                TextField("Document recovery interval (seconds)", value: $delay, format: .number)
                    .settingIdentifier("recoveryDelay")
                    .onSubmit { delay = min(3600, max(5, delay)) }
                    // Update the live NSDocumentController as well as the persisted value.
                    // Autosave scheduling already in use should see the same supported
                    // interval.
                    .onChange(of: delay) {
                        if defaults === UserDefaults.standard {
                            NSDocumentController.shared.autosavingDelay = TimeInterval(min(3600, max(5, delay)))
                        }
                    }
                ArchivedTakeFields(defaults: defaults)
            }
        }
        .formStyle(.grouped)
    }
}
