import Foundation

enum DeliveryVerificationShortcuts {
    // Keep the suffixes stable across label changes. The registered action also distinguishes
    // controls that receive focus from buttons that activate.
    static let targets: Set<ShortcutTarget> = Set([
        ("verify", "Verify Exported Files", "Activate"),
        ("editSpecification", "Delivery Specification…", "Activate"),
        ("sampleRate", "Required sample rate (Hz)", "Focus"),
        ("channels", "Required channel count", "Focus"),
        ("loudness", "Target integrated loudness (LUFS)", "Focus"),
        ("tolerance", "Loudness tolerance (LU)", "Focus"),
        ("peak", "Maximum true peak (dBTP)", "Focus"),
        ("resetSpecification", "Reset Specification", "Activate"),
        ("saveSpecification", "Save Specification", "Activate"),
        ("back", "Back to Options", "Activate"),
        ("results", "Verification Results", "Activate"),
        ("files", "Verified output files", "Focus"),
        ("play", "Play Flagged Passage", "Activate"),
        ("stop", "Stop Flagged Passage", "Activate"),
        ("source", "Go to Source Passage", "Activate")
    ].map { ShortcutTarget(kind: "control", context: "Export Audio", name: "export.delivery." + $0.0, action: $0.2, label: $0.1) })
}
