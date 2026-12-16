import SwiftUI

/// Keep shared choices discoverable from the matching project pane. Editing
/// them requires moving to the application window so the scope is explicit.
struct SharedSetting<Content: View>: View {
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    let title: String
    let pane: SettingsPane
    let key: String
    let content: Content

    init(_ title: String, pane: SettingsPane, key: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.pane = pane
        self.key = key
        self.content = content()
    }

    var body: some View {
        if navigation?.project == nil {
            content
        } else {
            LabeledContent {
                Button("AUdit Settings…") { ApplicationActions.showSettings(pane, setting: key) }
                    .accessibilityLabel("Open " + title + " in AUdit Settings")
                    .accessibilityIdentifier(key)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if !title.hasSuffix("on this Mac") {
                        Text("All documents").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .helpTag("This setting applies to all documents on this Mac.")
        }
    }
}
