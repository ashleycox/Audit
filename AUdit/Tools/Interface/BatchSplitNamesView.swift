import SwiftUI

struct BatchSplitNamesView: View {
    @Environment(\.dismiss) private var dismiss
    @State var naming: BatchSplit.Naming
    let apply: (BatchSplit.Naming) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Output Names").font(.headline).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow { field("Folder suffix", id: "batchSplit.folderSuffix", text: $naming.folderSuffix) }
                GridRow { field("Piece prefix", id: "batchSplit.piecePrefix", text: $naming.piecePrefix) }
            }
            Text(naming.isValid
                 ? "Interview \(naming.normalized.folderSuffix)/\(naming.normalized.piecePrefix) 001.wav"
                 : "Use 1–100 bytes per name, with no slashes, colons or control characters. The piece prefix cannot start with a period.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("batchSplit.cancelNames")
                // Publish normalized names only on confirmation. Editing text in the sheet leaves
                // the current preview names alone.
                Button("Apply Names") { if naming.isValid { apply(naming.normalized) } }
                    .disabled(!naming.isValid)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("batchSplit.applyNames")
            }
        }
        .padding(20)
        .frame(width: 420)
        .shortcutScope(BatchSplitShortcuts.namesScope)
    }

    private func field(_ title: String, id: String, text: Binding<String>) -> some View {
        Group {
            Text(title).accessibilityHidden(true)
            TextField(title, text: text)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier(id)
                .background {
                    BatchSplitControlAccess(id: id, label: title, control: .textField)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
        }
    }
}
