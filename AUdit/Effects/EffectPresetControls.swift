import SwiftUI

/// All built-in effect editors use the same name, save and remove controls.
/// Hosts decide which names they own. An inherited application preset can
/// be copied into a project but never removed from that project window.
struct EffectPresetControls: View {
    enum Kind { case effect, step, chain }
    let kind: Kind
    @Binding var name: String
    let valid: Bool
    let existing: (String) -> Bool
    let writable: (String) -> Bool
    let save: (String) -> Void
    let remove: (String) -> Void
    @State private var replacing: String?
    @State private var removing: String?

    private var field: String { kind == .chain ? "Chain name" : "Preset name" }
    private var objectName: String {
        switch kind {
        case .chain: "Chain"
        case .step: "Step Preset"
        case .effect: "Preset"
        }
    }

    private var key: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool {
        valid && ProjectPreferenceSchema.Rule.name(key) && (kind == .chain || key != "Default")
    }

    var body: some View {
        TextField(field, text: $name)
            .shortcutField(kind == .step ? "processing.stepName" : field)
            .accessibilityLabel(kind == .step ? "Step preset name" : field)
        Button("Save " + objectName, systemImage: "square.and.arrow.down") {
            if existing(key) { replacing = key }
            else { save(key); name = key }
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier(kind == .step ? "processing.saveStep" : "Save Preset")
        .helpTag(kind == .chain ? "Save the current steps under this name." : "Save these effect settings under this name.")
        .disabled(!canSave)
        .confirmationDialog("Replace the “\(key)” \(objectName.lowercased())?", isPresented: Binding(
            get: { replacing != nil }, set: { if !$0 { replacing = nil } }
        ), titleVisibility: .visible, presenting: replacing) { item in
            Button(kind == .chain ? "Replace Chain" : "Replace Preset", role: .destructive) {
                guard canSave, item == key else { return }
                save(item)
                name = item
            }
            Button("Cancel", role: .cancel) {}
        }
        Button("Remove " + objectName, systemImage: "trash") { removing = key }
            .labelStyle(.iconOnly)
            .accessibilityIdentifier(kind == .step ? "processing.removeStep" : "Remove Preset")
            .helpTag(kind == .chain ? "Remove the named chain and keep the steps in the editor." :
                        "Remove the named preset and keep the current settings.")
            .disabled(!writable(key))
            .confirmationDialog("Remove the “\(key)” \(objectName.lowercased())?", isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }
            ), titleVisibility: .visible, presenting: removing) { item in
                Button("Remove " + objectName, role: .destructive) {
                    guard writable(item) else { return }
                    remove(item)
                    name = ""
                }
                Button("Cancel", role: .cancel) {}
            }
    }
}
