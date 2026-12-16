import Foundation

@MainActor extension SettingEntry {
    static var recordingSharedKeys: Set<String> {
        ["recordingOffsets", "recordingCalibration.v1", "deviceBindings.v1",
         "waveformCacheMiB", "sessionRetention", "eventRetention", "analysisRetention", SpeechVoicePlan.key]
    }

    static func recordingEntries(in defaults: UserDefaults) -> [Self] {
        var entries = captionEntries + recipeEntries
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
        add(.devices, EquipmentRole.libraryKey, "Equipment roles", nil, "input playback monitor channels local mapping")
        add(.devices, EquipmentRole.localKey, "Device on this Mac", nil, "hardware binding channels")
        add(.devices, "playbackRole", "Playback role", "")
        add(.devices, "monitorRole", "Input monitoring role", "")
        add(.devices, "recordAvailableInputs", "Skip unavailable inputs on armed tracks", false)
        add(.devices, "recordWithoutMonitor", "Record without software monitoring if the output is unavailable", false)
        add(.recording, InputCalibration.key, "Loopback calibration", nil, "latency delay microphone interface")
        add(.recording, InputCalibration.offsetKey, "Project offset (frames)", 0, "advance delay timing")
        add(.recording, "projectRecordingOwnInput", "Choose a separate input for new tracks", false)
        add(.recording, "projectRecordingInput", "New project tracks", nil, "preferred input channels")
        for use in RecordingWarningOptions.Use.allCases where use != .waveform {
            let prefix = use.rawValue + " · "
            add(.recording, use.key("separate"), "Separate warnings for " + use.rawValue, false)
            add(.recording, use.key(RecordingWarningOptions.enabledKey), prefix + "Record input warnings", true)
            add(.recording, use.key(RecordingWarningOptions.thresholdKey), prefix + "Quiet input threshold (dBFS)", -60.0)
            add(.recording, use.key(RecordingWarningOptions.delayKey), prefix + "Quiet input warning delay (seconds)", 2.0)
            add(.recording, use.key(RecordingWarningOptions.dropoutKey), prefix + "Minimum live dropout (milliseconds)", 5.0)
        }
        add(.recording, "takePattern", "Take name pattern", "", "counter track date")
        add(.recording, "takeSplitRule", "Split take files", TakeFilePolicy.Rule.single.rawValue)
        add(.recording, "takeSplitSeconds", "Seconds per part", 3600)
        add(.recording, "takeSplitMB", "Maximum MB per part", 1000)
        add(.storage, "waveformCacheMiB", "Waveform cache (MiB)", 32, "memory budget")
        add(.storage, "sessionRetention", "Keep waveform sessions", 0, "local retention undo")
        add(.storage, "eventRetention", "Keep recorded levels and warnings", 0, "local retention history")
        add(.storage, "analysisRetention", "Keep recorded captions and sound analysis", 0, "local retention transcripts")
        add(.storage, "keepRecordingHistory", "Save recording history with new takes", true, "local speech warnings")
        add(.generators, "generator.speech.language", "Text to Speech · Voice language", "", "locale")
        add(.generators, "generator.speech.intendedName", "Text to Speech · Intended voice name", "", "narrator")
        add(.generators, SpeechVoicePlan.key, "Text to Speech · Use on this Mac", nil, "voice replacement")
        return entries
    }
}
