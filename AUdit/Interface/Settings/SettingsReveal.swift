import SwiftUI

/// Scope every search request to the hosting view. Two windows may be showing
/// the same pane, and the same field can be requested twice in succession.
struct SettingsReveal: Equatable {
    let key: String
    private let request = UUID()
}

extension EnvironmentValues {
    @Entry var settingsReveal: SettingsReveal?
}

private struct RevealSetting: ViewModifier {
    @Environment(\.settingsReveal) private var request
    let perform: (String) -> Void

    func body(content: Content) -> some View {
        content.onChange(of: request, initial: true) { _, value in
            if let value { perform(value.key) }
        }
    }
}

extension View {
    func onSettingsReveal(_ perform: @escaping (String) -> Void) -> some View {
        modifier(RevealSetting(perform: perform))
    }
}
