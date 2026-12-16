import SwiftUI

extension EnvironmentValues {
    /// Resolve changes once per form, using the same source as Compare Settings.
    @Entry var modifiedSettingsGroups: Set<SettingsGroup> = []
    @Entry var assignedGroupControls: [SettingsGroup: [ShortcutTarget]] = [:]
}

/// Keep the disclosure in the form's normal keyboard loop. Each child
/// remains a native form row, including toggles with trailing controls,
/// keyboard steppers and nested panels with their own focus management.
struct SettingsSection<Content: View>: View {
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @Environment(\.modifiedSettingsGroups) private var modified
    @Environment(\.assignedGroupControls) private var assigned
    let group: SettingsGroup

    private var targets: [ShortcutTarget] {
        let standard = group.shortcutTargets
        guard let extras = assigned[group] else { return standard }
        return standard + extras.filter { !standard.contains($0) }
    }
    @ViewBuilder let content: () -> Content

    init(_ group: SettingsGroup, @ViewBuilder content: @escaping () -> Content) {
        self.group = group
        self.content = content
    }

    var body: some View {
        if let navigation {
            let open = Binding(
                get: { navigation.expandedGroups.contains(group) },
                set: { navigation.expand(group, $0) }
            )
            let changed = modified.contains(group)
            let state = open.wrappedValue ? "Expanded" : "Collapsed"
            let source = navigation.project == nil ? "Changed" : "Project override"
            Section {
                Button {
                    navigation.setDisclosure(group, open: !open.wrappedValue)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: open.wrappedValue ? "chevron.down" : "chevron.forward")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .frame(width: 12).accessibilityHidden(true)
                        Text(group.title).fontWeight(.medium)
                        Spacer(minLength: 8)
                        if changed { Text(source).font(.callout).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(group.shortcutID)
                .accessibilityLabel(group.title)
                .accessibilityValue(changed ? state + ", " + source : state)
                .accessibilityHint(open.wrappedValue ? "Hide these settings." : "Show these settings.")
                .onKeyPress(.rightArrow) {
                    navigation.setDisclosure(group, open: true)
                    return .handled
                }
                .onKeyPress(.leftArrow) {
                    navigation.setDisclosure(group, open: false)
                    return .handled
                }
                .revealShortcuts(targets, whenExpanded: open)
                if open.wrappedValue { content() }
            }
        } else {
            // A component embedded on its own has no sidebar or search model.
            Section(group.title, content: content)
        }
    }
}

extension SettingsNavigation {
    func expand(_ group: SettingsGroup, _ open: Bool) {
        guard group.pane == pane else { return }
        if open { expandedGroups.insert(group) }
        else { expandedGroups.remove(group) }
    }

    func modifiedGroups(in entries: [SettingEntry]) -> Set<SettingsGroup> {
        var result = Set<SettingsGroup>()
        for entry in entries {
            if pane == .recording, SettingsGroup.historyKeys.contains(entry.key), changed(entry) {
                result.insert(.recordingHistory)
            }
            guard entry.pane == pane, let group = entry.group, !result.contains(group) else { continue }
            if changed(entry) { result.insert(group) }
        }
        return result
    }
}
