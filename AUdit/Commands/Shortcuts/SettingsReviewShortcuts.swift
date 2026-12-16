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
            add(scope, "open", "Review…")
            add(scope, "undo", "Undo Reset")
            add(scope, "help", "Help")
            add(scope, "back", "Back to Results")
            add(scope, "warnMix", "Restore Save Mix Warning")
        }
        add("Project Settings", "transfer", "Transfer…")
        add("AUdit Settings", "warnKeys", "Restore Shortcut Warning")
        result.insert(.init(kind: "control", context: "Save Audio Mix", name: "layeredSave.suppress", action: "Activate", label: "Save mix warning"))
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
