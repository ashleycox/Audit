import Foundation

/// Register named controls before opening the sheet. Variable rows and
/// native picker choices also use the app's live accessibility discovery.
@MainActor enum WaveformShortcutCatalogue {
    static var targets: Set<ShortcutTarget> {
        var controls = Set<ShortcutTarget>()
        for (id, title, verb) in [
            ("crossfade.curve", "Curve", "Activate")
        ] {
            controls.insert(.init(kind: "control", context: TimelineCrossfadeSheet.scope, name: id, action: verb, label: title))
        }
        return controls
    }
}
