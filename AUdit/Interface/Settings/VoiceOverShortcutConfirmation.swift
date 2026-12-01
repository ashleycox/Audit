import SwiftUI

struct VoiceOverShortcutConfirmation: ViewModifier {
    enum Choice { case cancel, useAnyway }

    @Binding var warning: VoiceOverShortcutWarning?
    let confirm: (VoiceOverShortcutApproval) -> Void
    @State private var dontAskAgain = false

    func body(content: Content) -> some View {
        content.alert("Use VoiceOver shortcuts in AUdit?", isPresented: Binding(
            get: { warning != nil },
            set: { if !$0 { warning = nil } }
        ), presenting: warning) { _ in
            Button("Cancel", role: .cancel) { Self.respond(.cancel, suppression: $dontAskAgain, confirm: confirm) }
                .keyboardShortcut(.defaultAction)
            Button("Use Anyway") { Self.respond(.useAnyway, suppression: $dontAskAgain, confirm: confirm) }
        } message: { warning in
            Text(warning.localizedDescription)
        }
        .dialogSuppressionToggle("Don’t ask again", isSuppressed: $dontAskAgain)
    }

    static func respond(_ choice: Choice, suppression: Binding<Bool>,
                        confirm: (VoiceOverShortcutApproval) throws -> Void) rethrows {
        // Read and clear the temporary suppression flag on either response. Only Use Anyway
        // forwards approval or persistent suppression to the caller.
        let suppress = suppression.wrappedValue
        suppression.wrappedValue = false
        if choice == .useAnyway { try confirm(suppress ? .dontAskAgain : .allowOnce) }
    }
}
