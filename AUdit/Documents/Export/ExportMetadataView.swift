import SwiftUI

struct ExportMetadataView: View {
    @Bindable var options: MultipleExportOptions

    private var warnings: [String] {
        guard case .success(let plan) = options.plan else { return [] }
        return AudioEncoding.allCases.flatMap { plan.metadata[$0]?.warnings ?? [] }
    }

    var body: some View {
        Form {
            Section {
                ForEach(ExportMetadataPolicy.Field.allCases, id: \.self) { field in
                    let policy = Binding<ExportMetadataPolicy.Rule>(
                        get: { options.metadata[field] },
                        set: { rule in
                            options.answers[field] = nil
                            options.metadata[field] = rule
                        })
                    Picker(field.label, selection: policy) {
                        ForEach(ExportMetadataPolicy.Rule.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.accessibilityIdentifier("export.metadata." + field.rawValue)
                    if options.metadata[field] == .ask {
                        Picker("This export", selection: $options.answers[field]) {
                            Text("Choose…").tag(Bool?.none)
                            Text(field == .unsupported ? "Require compatible format" : "Preserve").tag(true as Bool?)
                            Text("Omit").tag(false as Bool?)
                        }
                        .accessibilityLabel(field.label + " for this export")
                        .accessibilityIdentifier("export.answer." + field.rawValue)
                    }
                }
            } header: {
                Text("Metadata rules for all checked formats")
            } footer: {
                Text("Use encoder settings keeps the individual format choices. Ask saves the question with the setup and uses your answer for this export only.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Format limits") {
                Text("Private tags are fields outside File Information. Some can travel only in the original container. Choose Preserve for unsupported fields to require a compatible output format.")
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }.formStyle(.grouped)
    }
}
