import Foundation

enum DeliveryVerificationShortcuts {
    // Keep the suffixes stable across label changes. The registered action also distinguishes
    // controls that receive focus from buttons that activate.
    static let targets: Set<ShortcutTarget> = Set([
        ("cancelReplace", "Cancel Replacement", "Activate"),
        ("confirmReplace", "Replace Files", "Activate"),
        ("search", "Search outputs", "Focus"),
        ("failed", "Review Failed Only", "Activate"),
        ("all", "All Outputs", "Activate"),
        ("metadata", "Metadata Rules…", "Activate"),
        ("setups", "Export Setups…", "Activate"),
        ("useSetup", "Use Setup", "Activate"),
        ("deleteSetup", "Delete Setup…", "Activate"),
        ("setupName", "Setup name", "Focus"),
        ("setupVerification", "Verify files", "Activate"),
        ("saveSetup", "Save Setup", "Activate"),
        ("cancelSetup", "Cancel Change", "Activate"),
        ("confirmSetup", "Confirm Change", "Activate"),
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
        .union(ExportCorrection.allCases.map {
            ShortcutTarget(kind: "control", context: "Export Audio", name: "export.fix." + $0.field, action: "Activate", label: "Edit " + $0.rawValue)
        })
        .union(ExportMetadataPolicy.Field.allCases.flatMap { field in
            [ShortcutTarget(kind: "control", context: "Export Audio", name: "export.metadata." + field.rawValue,
                            action: "Activate", label: field.label),
             ShortcutTarget(kind: "control", context: "Export Audio", name: "export.answer." + field.rawValue,
                            action: "Activate", label: field.label + " for this export")]
        })
        .union([ShortcutTarget(kind: "control", context: "Export Audio", name: ExportSetup.key, action: "Activate", label: "Export setups")])
        .union([("deleteSetup", "Delete Setup…"), ("confirmSetup", "Confirm Change"), ("cancelSetup", "Cancel Change")].map {
            ShortcutTarget(kind: "control", context: "AUdit Settings", name: "export.delivery." + $0.0, action: "Activate", label: $0.1)
        })
}
