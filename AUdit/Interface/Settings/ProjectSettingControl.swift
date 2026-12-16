import SwiftUI

extension SettingEntry {
    var keepInProjectTitle: String { "Keep This Value in Project, " + label }
    var useApplicationTitle: String { "Use Application Setting for " + label }

    /// The take folder and recovery settings appear in Recording and in
    /// their permanent homes. Reset, Undo and pins must agree in both.
    func appears(in section: SettingsPane) -> Bool {
        pane == section || (section == .recording && (key == "takesFolder" || SettingsGroup.historyKeys.contains(key)))
    }

    var isProjectValue: Bool {
        isValue && pane != .shortcuts && !ProjectPreferenceSchema.shared.contains(key)
    }
}

extension SettingsNavigation {
    /// Build one index for the form. Looking up the catalogue for every row
    /// would repeatedly enumerate the user's installed plug-ins and presets.
    func projectSettingRows(in entries: [SettingEntry]) -> [String: SettingEntry] {
        guard project != nil else { return [:] }
        return Dictionary(uniqueKeysWithValues: entries.filter { appearsInPane($0) }.map { ($0.key, $0) })
    }

    private func appearsInPane(_ entry: SettingEntry) -> Bool {
        entry.isProjectValue && entry.appears(in: pane)
    }

    /// A hidden dependent value is still available through Compare, search
    /// and existing Use Application Setting keyboard assignments.
    var overridesInPane: [SettingEntry] {
        guard let project else { return [] }
        return entries.filter { appearsInPane($0) && project.overrides($0) }
    }

    @discardableResult func inherit(_ key: String) -> Bool {
        guard sheet == nil, let entry = overridesInPane.first(where: { $0.key == key }) else { return false }
        return setOverride(false, for: entry)
    }

    /// Recheck the source on activation. An old inheritance shortcut must
    /// never pin an already reset value, even if the display has refreshed.
    @discardableResult func setOverride(_ keep: Bool, for entry: SettingEntry) -> Bool {
        guard let project, entry.isProjectValue, project.overrides(entry) != keep else { return false }
        if keep {
            guard project.canPin(entry) else { return false }
            project.pin(entry)
            revision += 1
        } else {
            // Most controls follow the preference domain live. The generator
            // editors also retain drafts that must reload after a reset.
            reset([entry], reloadForm: entry.pane == .generators)
        }
        return project.overrides(entry) == keep
    }
}

extension EnvironmentValues {
    @Entry var projectSettingRows: [String: SettingEntry] = [:]
}

extension View {
    /// Ordinary form controls use one key for search, shortcuts and storage.
    func settingIdentifier(_ key: String) -> some View {
        accessibilityIdentifier(key).projectSetting(key)
    }

    /// Compound controls and legacy shortcut IDs specify the storage key
    /// separately so they keep their established keyboard assignments.
    func projectSetting(_ key: String, busy: Bool = false) -> some View {
        modifier(ProjectSettingControl(key: key, busy: busy))
    }
}

private struct ProjectSettingControl: ViewModifier {
    let key: String
    let busy: Bool
    @Environment(\.projectSettingRows) private var rows
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?

    /// A newly scanned plug-in may have no stored editor preference yet.
    /// It still has a default choice the project can explicitly keep.
    private var entry: SettingEntry? {
        if let row = rows[key] { return row }
        guard ProjectPreferenceSchema.isPlugin(key) else { return nil }
        return SettingEntry.pluginEditor(key)
    }

    func body(content: Content) -> some View {
        if let navigation, let project = navigation.project, let entry {
            let _ = navigation.revision
            let pinned = project.overrides(entry)
            let available = pinned || project.canPin(entry)
            let title = pinned ? entry.useApplicationTitle : entry.keepInProjectTitle
            HStack(spacing: 8) {
                content
                Button {
                    navigation.setOverride(!pinned, for: entry)
                } label: {
                    Label(title, systemImage: pinned ? "pin.fill" : "pin")
                        .labelStyle(.iconOnly)
                        .frame(width: 20, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(pinned ? Color.primary : Color.secondary)
                .accessibilityIdentifier((pinned ? "inherit." : "pin.") + key)
                .accessibilityValue(pinned ? "Project override" : "Inherited from AUdit")
                .helpTag(available ? (pinned ? "Use Application Setting" : "Keep This Value in Project") : "Choose a value to keep in the project.")
                .disabled(busy || !available)
            }
        } else {
            content
        }
    }
}
