import Foundation

@MainActor extension SettingEntry {
    static var recordingSharedKeys: Set<String> {
        ["recordingOffsets", "recordingCalibration.v1", "deviceBindings.v1"]
    }

    static func recordingEntries(in defaults: UserDefaults) -> [Self] {
        var entries: [Self] = []
        func add(_ pane: SettingsPane, _ key: String, _ title: String, _ factory: Any?, _ aliases: String = "") {
            entries.append(Self(pane: pane, key: key, label: title, factory: factory, keywords: aliases))
        }
        for signal in MeterProfile.Signal.allCases {
            let name = signal.rawValue
            // The four original source fields are already in the main catalogue.
            if signal != .source {
                add(.display, signal.key("linked"), "Use source settings for \(name.lowercased()) meters", false, "link")
                add(.display, signal.key("meterStyle"), "\(name) meters", "peak", "true peak RMS momentary loudness")
                add(.display, signal.key("meterFloor"), "\(name) meter floor", -60)
                add(.display, signal.key("meterHoldSeconds"), "\(name) peak hold", 0)
                add(.display, signal.key("meterResetWhenStopped"), "Reset \(name.lowercased()) peak hold when stopped", false)
            }
            add(.display, signal.key("meterAverageMS"), "\(name) RMS averaging", 50, "window meter")
            add(.display, signal.key("meterClipReset"), "\(name) overload reset", MeterProfile.ClipReset.hold.rawValue, "clipping")
            add(.display, signal.key("meterRelative"), "\(name) meter units", false, "dB LU relative")
            add(.display, signal.key("meterReference"), "\(name) meter reference", -18, "dB LU")
        }
        return entries
    }
}
