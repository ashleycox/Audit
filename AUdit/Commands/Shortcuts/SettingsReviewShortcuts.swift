import Foundation

/// The same control can be reached from either settings window. Keep
/// transfer, reset and value review distinct for context-specific bindings.
@MainActor enum SettingsReviewShortcuts {
    static var targets: Set<ShortcutTarget> {
        var result = Set<ShortcutTarget>()
        func add(_ scope: String, _ id: String, _ label: String, _ verb: String = "Activate") {
            result.insert(ShortcutTarget(kind: "control", context: scope, name: "settingReview." + id, action: verb, label: label))
        }
        for scope in ["AUdit Settings", "Project Settings"] {
            result.insert(.init(kind: "control", context: scope, name: "encoder.defaults.resetFormat",
                                action: "Activate", label: "Reset This Format…"))
            add(scope, "open", "Review…")
            add(scope, "undo", "Undo Reset")
            add(scope, "help", "Help")
            add(scope, "back", "Back to Results")
            add(scope, "warnMix", "Restore Save Mix Warning")
        }
        add("Project Settings", "transfer", "Transfer…")
        add("AUdit Settings", "warnKeys", "Restore Shortcut Warning")
        result.insert(.init(kind: "control", context: "Save Audio Mix", name: "layeredSave.suppress", action: "Activate", label: "Save mix warning"))
        for (scope, titles) in [("Save Audio Mix", ["Save Mix", "Save Project As…", "Cancel"]),
                                 ("Review Audio Save", ["Save", "Save a Separate Copy…", "Cancel"])] {
            for title in titles {
                result.insert(.init(kind: "control", context: scope, name: title, action: "Activate"))
            }
        }
        for scope in ["AUdit Settings", "Project Settings", PrivacyReview.scope] {
            let review = scope == PrivacyReview.scope
            let common = [(WorkPrivacy.analysis, "Keep analysis between scopes and with new takes"),
                          (WorkPrivacy.commands, "Remember Run Command searches and commands"),
                          ("keepRecordingHistory", "Save recording history with new takes"),
                          (ProjectListeningPreview.preferenceKey, "Include listening preview in saved projects")]
            let actions = review ? [("privacy.history", "Keep the last 50 project edits"), ("privacy.done", "Done")]
                                 : [("privacy.review", "Review Privacy…")]
            for (id, label) in common + actions {
                result.insert(.init(kind: "control", context: scope, name: id, action: "Activate", label: label))
            }
        }
        let transfer = SettingsTransferView.scope
        for (id, title) in [("export", "Export This Project"), ("copy", "Copy From Open Project"), ("import", "Import File…"),
                            ("mode", "Existing overrides"), ("include", "Include inherited values"), ("cancel", "Cancel"),
                            ("finish", "Apply or export reviewed settings")] {
            add(transfer, id, title)
        }
        for pane in SettingsPane.allCases where pane != .shortcuts {
            add(transfer, "section." + pane.rawValue, pane.title)
        }
        add(SettingsResetView.scope, "cancel", "Cancel")
        add(SettingsResetView.scope, "confirm", "Reset")
        add(SettingsResetView.scope, "values", "Settings to reset", "Focus")
        add(SettingsReviewView.scope, "search", "Search settings", "Focus")
        for (id, label) in [("filter", "Show"), ("show", "Show Setting"), ("help", "Help"), ("done", "Done"),
                            ("pin", "Keep or inherit selected setting")] {
            add(SettingsReviewView.scope, id, label)
        }
        for entry in SettingEntry.catalogue(in: .standard) where entry.isValue {
            add(SettingsReviewView.scope, "row." + entry.key, entry.pane.title + " › " + entry.label)
        }
        return result
    }
}
