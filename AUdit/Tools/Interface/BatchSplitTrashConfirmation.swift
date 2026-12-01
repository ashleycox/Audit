import SwiftUI

struct BatchSplitTrashConfirmation: View {
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Move originals to the Trash?")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("AUdit will move originals at the end of the batch, after saving all the pieces for each file.")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                // Give the escape action to cancellation so a dismissal cannot authorize moving the
                // originals.
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("batchSplit.cancelTrash")
                Button("Split and Move Originals", role: .destructive, action: confirm)
                    .accessibilityIdentifier("batchSplit.confirmTrash")
            }
        }
        .padding(20)
        .frame(width: 420)
        .shortcutScope(BatchSplitShortcuts.confirmationScope)
    }
}
