import SwiftUI

/// The settings pane and export review share the same draft, validation and
/// commit behaviour. The sheet captures its original format until dismissal.
struct DeliverySettingsRow: View {
    let format: AudioEncoding
    let defaults: UserDefaults
    @Binding var editing: Bool
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?

    var body: some View {
        let _ = navigation?.revision
        let current = DeliverySpecification.saved(for: format, in: defaults)
        VStack(alignment: .leading, spacing: 6) {
            Button("Edit \(format.displayName) Delivery Specification…") { editing = true }
                .accessibilityIdentifier(DeliverySpecification.key(format))
                .frame(maxWidth: .infinity, alignment: .leading)
                .projectSetting(DeliverySpecification.key(format))
            Text(current.summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Export Audio checks these limits when verification is on. The limits don’t convert or adjust the audio.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $editing) {
            VStack {
                DeliverySpecificationView(format: format, specification: current) {
                    $0.save(for: format, in: defaults)
                    editing = false
                }
                Divider()
                Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction).padding(.bottom)
            }
            .frame(minWidth: 530, minHeight: 430)
            .shortcutScope("Delivery Specification")
        }
    }
}
