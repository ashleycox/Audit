enum SpeedMeasurementShortcuts {
    static let scope = "Speed and Wow & Flutter"
    static let retiredReadTarget = ShortcutTarget(kind: "control", context: scope, name: "speedMeasurement.read", action: "Activate")

    // These identifiers connect the shortcut catalogue with the measurement window's focus and
    // activation controls.
    static let targets = Set([
        ("source", "Source", "Activate"),
        ("device", "Device", "Activate"),
        ("track", "Track", "Activate"),
        ("channel", "Input channel", "Activate"),
        ("refresh", "Refresh Inputs", "Activate"),
        ("reference", "Reference tone", "Activate"),
        ("customReference", "Custom frequency (Hz)", "Focus"),
        ("rpm", "Nominal speed (RPM)", "Focus"),
        ("duration", "Capture duration (seconds)", "Focus"),
        ("detector", "Measurement method", "Activate"),
        ("weighting", "Weighting", "Activate"),
        ("monitor", "Start Live Reading", "Activate"),
        ("capture", "Capture Sample", "Activate"),
        ("stop", "Stop or Cancel", "Activate"),
        ("format", "Report format", "Activate"),
        ("export", "Export Report…", "Activate")
    ].map { id, label, action in
        ShortcutTarget(kind: "control", context: scope, name: "speedMeasurement." + id, action: action, label: label)
    })
}
