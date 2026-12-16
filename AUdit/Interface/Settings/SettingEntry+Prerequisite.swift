import Foundation

extension SettingEntry {
    /// The same decision drives search text, Compare Settings and the
    /// control that receives focus. Looking up a hidden preference must
    /// never change its parent or create a project override.
    func prerequisite(in defaults: UserDefaults) -> (id: String, message: String)? {
        if let encoder, let option {
            return option.prerequisite(in: EncoderSettings.defaults(for: encoder, in: defaults))
        }
        switch key {
        case EditStatusWindow.refreshKey, EditStatusWindow.unitsKey:
            if !defaults.bool(forKey: EditStatusWindow.enabledKey) {
                return (EditStatusWindow.enabledKey, "Turn on Enable Edit Status readout.")
            }
        case "spokenPrecision" where defaults.string(forKey: "spokenTimeUnits") == "frames":
            return ("spokenTimeUnits", "Choose Seconds for spoken positions.")
        case "ruler.secondOrigin" where defaults.string(forKey: "ruler.secondary") ?? "off" == "off":
            return ("ruler.secondary", "Choose a second ruler.")
        case "openingZoomSeconds" where !defaults.bool(forKey: "openingZoomCustom"):
            return ("openingZoomCustom", "Turn on Open documents at a fixed zoom.")
        case "cutPreviewBefore", "cutPreviewAfter":
            if defaults.object(forKey: "cutPreviewLinked") as? Bool ?? true {
                return ("cutPreviewLinked", "Turn off Use bracket preview duration on both sides of a cut.")
            }
        case "takeSplitSeconds", "takeSplitMB":
            let rule: TakeFilePolicy.Rule = key == "takeSplitSeconds" ? .seconds : .megabytes
            if defaults.string(forKey: "takeSplitRule") != rule.rawValue {
                return ("takeSplitRule", "Choose \(rule.rawValue) for Split take files.")
            }
        case "recordTempo" where defaults.integer(forKey: "recordCountIn") <= 0:
            return ("recordCountIn", "Set a count-in of at least one beat.")
        case "projectRecordingInput" where !defaults.bool(forKey: "projectRecordingOwnInput"):
            return ("projectRecordingOwnInput", "Turn on Choose a separate input for new tracks.")
        case "newProjectRate" where !(defaults.string(forKey: "newProjectTemplate") ?? "").isEmpty:
            return ("newProjectTemplate", "Choose Empty project as the starting template.")
        case "playbackDevice", "playbackPair", "monitorDevice", "monitorPair":
            let role = key.hasPrefix("playback") ? "playbackRole" : "monitorRole"
            if !(defaults.string(forKey: role) ?? "").isEmpty {
                return (role, "Choose Direct device to select the output and channels here.")
            }
        case "playbackRole", "monitorRole":
            let kind: EquipmentRole.Kind = key == "playbackRole" ? .playback : .monitor
            if (defaults.string(forKey: key) ?? "").isEmpty,
               !EquipmentRole.library(defaults).contains(where: { $0.kind == kind }) {
                return (SettingsGroup.equipment.shortcutID, "Add a \(kind.title.lowercased()) role in Equipment roles.")
            }
        case "generator.speech.list" where defaults.string(forKey: "generator.speech.punctuation") != SpeechPunctuationMode.some.rawValue:
            return ("generator.speech.punctuation", "Choose Speak some to select a list.")
        case "generator.speech.punctuationPhrasing" where ![SpeechPunctuationMode.some.rawValue, SpeechPunctuationMode.all.rawValue]
            .contains(defaults.string(forKey: "generator.speech.punctuation") ?? ""):
            return ("generator.speech.punctuation", "Choose Speak some or Speak all to change punctuation phrasing.")
        case "defaults.tone.pulseWidth" where defaults.string(forKey: "defaults.tone.wave") != ToneGenerator.Wave.pulse.rawValue:
            return ("defaults.tone.wave", "Choose Pulse for Waveform to change the pulse width.")
        case "defaults.tone.harmonics" where defaults.string(forKey: "defaults.tone.wave") != ToneGenerator.Wave.harmonics.rawValue:
            return ("defaults.tone.wave", "Choose Custom harmonics for Waveform to change the weights.")
        case "defaults.tone.endFrequency" where defaults.string(forKey: "defaults.tone.sweep") == nil ||
            defaults.string(forKey: "defaults.tone.sweep") == ToneGenerator.Sweep.fixed.rawValue:
            return ("defaults.tone.sweep", "Choose Linear or Logarithmic for Frequency sweep to change the end frequency.")
        case "defaults.noise.spectrum" where defaults.string(forKey: "defaults.noise.color") != NoiseGenerator.Color.spectrum.rawValue:
            return ("defaults.noise.color", "Choose Custom spectrum for Noise colour to change the points.")
        default: break
        }

        // Each repeated group has its own parent. Match by storage key so
        // changing one detector or warning profile never affects another.
        if key.hasPrefix("warning."),
           let use = RecordingWarningOptions.Use.allCases.first(where: { $0 != .waveform && key.hasPrefix($0.key("")) }),
           key != use.key("separate"), !defaults.bool(forKey: use.key("separate")) {
            return (use.key("separate"), "Turn on Separate warnings for \(use.rawValue).")
        }
        if key.hasPrefix("audition."),
           let tool = AuditionContext.Tool.allCases.first(where: { key == $0.key("in") || key == $0.key("out") }),
           defaults.string(forKey: tool.key("source")) != AuditionContext.Source.custom.rawValue {
            return (tool.key("source"), "Choose Separate times for \(tool.rawValue).")
        }
        if key.hasPrefix("detection."),
           let tool = DetectionTool.allCases.first(where: { $0.key("channel") == key }),
           defaults.string(forKey: tool.key("channels")) != DetectionOptions.Channels.one.rawValue {
            return (tool.key("channels"), "Set Channel rule to One channel.")
        }
        if key.hasPrefix("navigation.") || key == "skipSeconds" {
            for distance: NavigationDistance in [.seek, .skip, .fineEdge, .coarseEdge] {
                if let unit = distance.units.first(where: { distance.key($0) == key }), distance.configuredUnit(in: defaults) != unit {
                    return (distance.unitKey, "Choose \(unit.title) in the units menu.")
                }
            }
        }
        if key.hasPrefix("meter") {
            let signal = MeterProfile.Signal.profile(for: key)
            if signal != .source, key != signal.key("linked"), defaults.bool(forKey: signal.key("linked")) {
                return (signal.key("linked"), "Turn off Use source settings for \(signal.rawValue.lowercased()) meters.")
            }
            if key == signal.key("meterAverageMS"), defaults.string(forKey: signal.key("meterStyle")) != MeterProfile.Style.rms.rawValue {
                return (signal.key("meterStyle"), "Choose Root mean square for the meter.")
            }
            if key == signal.key("meterReference"), !defaults.bool(forKey: signal.key("meterRelative")) {
                return (signal.key("meterRelative"), "Choose meter units relative to a reference.")
            }
        }
        return nil
    }
}
