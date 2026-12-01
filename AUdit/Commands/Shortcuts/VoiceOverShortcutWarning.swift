import Foundation

enum VoiceOverShortcutApproval {
    case allowOnce, dontAskAgain
}

struct VoiceOverShortcutWarning: LocalizedError {
    let chords: Set<ShortcutChord>

    // Name individual chords in a short warning. For a large import, report a count so the
    // dialog and its spoken message stay manageable.
    var errorDescription: String? {
        if chords.count > 8 {
            return "\(chords.count.formatted()) shortcuts in this preset use Control and Option, the standard VoiceOver modifiers. VoiceOver may handle these key presses before AUdit receives them."
        }
        let keys = chords.map(\.label).sorted().formatted(.list(type: .and))
        let agreement = chords.count == 1 ? "uses" : "use"
        return "\(keys) \(agreement) Control and Option, the standard VoiceOver modifiers. VoiceOver may handle the key press before AUdit receives it."
    }
}
