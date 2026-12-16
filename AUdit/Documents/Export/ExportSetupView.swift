import SwiftUI

/// The export window edits the draft. This view always shows the stored
/// version, even while the user experiments with other encoders.
struct ExportSetupView: View {
    @AppStorage(ExportSetup.key) private var data = Data()
    let options: MultipleExportOptions?
    var returnToOptions: () -> Void = {}
    @State private var name = ""
    @State private var selection = ""
    @State private var verification = ExportSetup.Verification.automatic
    @State private var confirmation: Change?
    @State private var message = ""

    private enum Change {
        case delete(ExportSetup), replace(ExportSetup, ExportSetup)
        var title: String {
            switch self {
            case .delete(let setup): "Delete ‘" + setup.name + "’?"
            case .replace(let old, _): "Replace ‘" + old.name + "’ with the current options?"
            }
        }
    }

    var body: some View {
        if let library = try? ExportSetup.decode(data) {
            if !library.isEmpty {
                let current = library.first { $0.id == selection } ?? library.first
                Picker("Export setups", selection: Binding(get: { current?.id ?? "" }, set: { id in
                    selection = id
                    confirmation = nil
                    message = ""
                })) {
                    ForEach(library) { setup in Text(setup.name).tag(setup.id) }
                }.accessibilityIdentifier(ExportSetup.key)
                if let current {
                    Text(current.description).fixedSize(horizontal: false, vertical: true)
                        .font(.callout).textSelection(.enabled)
                    HStack {
                        if let options {
                            Button("Use Setup") {
                                do {
                                    try options.apply(current)
                                    returnToOptions()
                                } catch { message = error.localizedDescription }
                            }.accessibilityIdentifier("export.delivery.useSetup")
                        }
                        Button("Delete Setup…") {
                            confirmation = .delete(current)
                            message = ""
                        }.accessibilityIdentifier("export.delivery.deleteSetup")
                    }.disabled(confirmation != nil)
                }
            } else {
                Text("No saved export setups.").foregroundStyle(.secondary)
                    .accessibilityIdentifier(ExportSetup.key)
            }

            if options != nil {
                Text("Save current export options").font(.headline)
                TextField("Setup name", text: $name).accessibilityIdentifier("export.delivery.setupName")
                Picker("Verify files", selection: $verification) {
                    ForEach(ExportSetup.Verification.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.accessibilityIdentifier("export.delivery.setupVerification")
                Text("Setups use the destination and delivery requirements on this Mac or in the current project. Marker and range choices use their order in the new source.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Save Setup") { save(library) }
                    .disabled(confirmation != nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("export.delivery.saveSetup")
                    .onAppear { verification = options?.setupVerification ?? .automatic }
            }
            if let confirmation {
                Text(confirmation.title).font(.headline)
                HStack {
                    Button("Cancel Change") { self.confirmation = nil }
                        .accessibilityIdentifier("export.delivery.cancelSetup")
                    Button("Confirm Change", role: .destructive) { confirm(confirmation, in: library) }
                        .accessibilityIdentifier("export.delivery.confirmSetup")
                }
            }
        } else {
            Text("The saved export setups could not be read. Reset Export setups in Files & Export before saving another.")
        }
        if !message.isEmpty { Text(message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
    }

    private func save(_ library: [ExportSetup]) {
        guard let options else { return }
        do {
            let setup = try ExportSetup(name: name, options: options, verification: verification)
            if let old = library.first(where: { $0.id == setup.id }) {
                confirmation = .replace(old, setup)
                message = ""
                return
            }
            data = try ExportSetup.encoded(library + [setup])
            selection = setup.id
            message = "Saved ‘" + setup.name + "’."
        } catch { message = error.localizedDescription }
    }

    private func confirm(_ change: Change, in library: [ExportSetup]) {
        defer { confirmation = nil }
        let original: ExportSetup
        let replacement: [ExportSetup]
        switch change {
        case .delete(let setup): original = setup; replacement = []
        case .replace(let old, let revised): original = old; replacement = [revised]
        }
        guard library.contains(original) else {
            message = "The saved setup changed. Select it again."
            return
        }
        do {
            let updated = library.filter { $0.id != original.id } + replacement
            data = try ExportSetup.encoded(updated)
            selection = replacement.first?.id ?? updated.first?.id ?? ""
            message = replacement.isEmpty ? "Deleted ‘" + original.name + "’." : "Updated ‘" + original.name + "’."
        } catch { message = error.localizedDescription }
    }
}
