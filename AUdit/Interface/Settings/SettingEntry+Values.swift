import Foundation

extension SettingEntry {
    // Render the preference using its pane's vocabulary and units. Some displayed choices
    // depend on multiple persisted values, so a raw defaults value can be misleading.
    func summary(in defaults: UserDefaults, shortcuts: ShortcutStore) -> String? {
        let current: String
        let initial: String
        var instruction: String?
        if let encoder {
            guard let option else { return nil }
            let values = EncoderSettings.defaults(for: encoder, in: defaults)
            current = option.value(values)
            initial = option.value(EncoderSettings(encoding: encoder))
            instruction = option.prerequisite(in: values)?.message
        } else if let format = AudioEncoding.allCases.first(where: { DeliverySpecification.key($0) == key }) {
            return DeliverySpecification.saved(for: format, in: defaults).summary
        } else if key == "generator.speech.manageVoices" {
            return "Opens voice settings in macOS."
        } else if key == SpeechPreviewLength.key {
            current = SpeechPreviewLength.value(in: defaults).formatted()
            initial = SpeechPreviewLength.standard.formatted()
        } else if key == SpeechPunctuationPreset.storageKey {
            let count = SpeechPunctuationPreset.load(defaults: defaults).count
            return count == 1 ? "1 saved list" : "\(count.formatted()) saved lists"
        } else if key == "generator.speech.list" {
            let list = SpeechGeneratorOptions.load(defaults: defaults).list
            current = list.presetID.flatMap { id in SpeechPunctuationPreset.load(defaults: defaults).first { $0.id == id }?.name }
                ?? "Custom list (\(list.rules.count.formatted()) entries)"
            initial = "Custom list (\(SpeechPunctuationRule.startingList.count.formatted()) entries)"
            if defaults.string(forKey: "generator.speech.punctuation") != SpeechPunctuationMode.some.rawValue {
                instruction = "Choose Speak some to select a list."
            }
        } else if key == "shortcutLibrary.v1" {
            current = shortcuts.activeName
            initial = ShortcutPreset.factory.name
        } else if key == NavigationDistance.fineEdge.unitKey {
            let distance = NavigationDistance.fineEdge
            current = distance.configuredUnit(in: defaults).title
            initial = distance.initialUnit.title
        } else {
            current = display(defaults.object(forKey: key) ?? factory)
            initial = display(factory)
            switch key {
            case NavigationDistance.fineEdge.key(.interval):
                if NavigationDistance.fineEdge.configuredUnit(in: defaults) != .interval {
                    instruction = "Choose Time interval in Fine nudge units to use this step."
                }
            case EditStatusWindow.refreshKey, EditStatusWindow.unitsKey:
                if !defaults.bool(forKey: EditStatusWindow.enabledKey) {
                    instruction = "Turn on Enable Edit Status readout to change this setting."
                }
            case "generator.speech.punctuationPhrasing" where ![SpeechPunctuationMode.some.rawValue, SpeechPunctuationMode.all.rawValue]
                .contains(defaults.string(forKey: "generator.speech.punctuation") ?? ""):
                instruction = "Choose Speak some or Speak all to change punctuation phrasing."
            case "defaults.tone.pulseWidth" where defaults.string(forKey: "defaults.tone.wave") != ToneGenerator.Wave.pulse.rawValue:
                instruction = "Choose Pulse for Waveform to change the pulse width."
            case "defaults.tone.harmonics" where defaults.string(forKey: "defaults.tone.wave") != ToneGenerator.Wave.harmonics.rawValue:
                instruction = "Choose Custom harmonics for Waveform to change the weights."
            case "defaults.tone.endFrequency" where defaults.string(forKey: "defaults.tone.sweep") == nil ||
                defaults.string(forKey: "defaults.tone.sweep") == ToneGenerator.Sweep.fixed.rawValue:
                instruction = "Choose Linear or Logarithmic for Frequency sweep to change the end frequency."
            case "defaults.noise.spectrum" where defaults.string(forKey: "defaults.noise.color") != NoiseGenerator.Color.spectrum.rawValue:
                instruction = "Choose Custom spectrum for Noise colour to change the points."
            default: break
            }
        }
        let values = current == initial ? "Current and factory value, " + current : "Current, " + current + ". Factory default, " + initial
        return [values, instruction].compactMap { $0 }.joined(separator: ". ")
    }

    func display(_ value: Any?) -> String {
        if key == ExportSetup.key {
            guard let data = value as? Data, let setups = try? ExportSetup.decode(data) else { return "Unavailable" }
            return setups.isEmpty ? "No setups" : setups.map { $0.name + " · " + $0.description }.joined(separator: "\n")
        }
        if key == WaveformWindowLayout.toolbar {
            guard let data = value as? Data, let items = try? JSONDecoder().decode([String].self, from: data) else { return "Default toolbar" }
            return items.compactMap { EditorCommand(rawValue: $0)?.title }.joined(separator: ", ")
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "On" : "Off" }
            switch key {
            case NavigationDistance.fineEdge.key(.interval):
                return (NudgeInterval(rawValue: Int(exactly: number.doubleValue) ?? 0) ?? .initial).title
            case "generator.speech.rate", "generator.speech.volume": return number.doubleValue.formatted(.percent)
            case "generator.speech.pitch": return number.doubleValue.formatted() + "×"
            default: break
            }
            switch (key, number.intValue) {
            case (PlaybackChannelMode.key, let mode): return (PlaybackChannelMode(rawValue: mode) ?? .stereo).title
            case ("snapReference", 0): return "First selected channel"
            case ("outputBufferFrames", 0): return "Device setting"
            case ("playbackPair", 0), ("monitorPair", 0): return "Device layout"
            case ("archivedTakeRetention", 0): return "Indefinitely"
            case ("overviewHeight", 0): return "Automatic"
            default: return number.doubleValue.formatted(.number.precision(.fractionLength(0...6)))
            }
        }
        if let text = value as? String {
            if key == EditStatusWindow.unitsKey { return text == "frames" ? "Sample frames" : "Time" }
            if key == "previewRangeUnits" { return text == "seconds" ? "Seconds" : "Sample frames" }
            if key == EditorDisplay.Key.textSize { return (EditorDisplay.TextSize(rawValue: text) ?? .standard).title }
            if key == EditorDisplay.Key.transportLabels { return (EditorDisplay.TransportLabels(rawValue: text) ?? .automatic).title }
            if key == TimelineBrowserState.filterKey { return (TimelineBrowserFilter(rawValue: text) ?? .all).title }
            if key == TimelineBrowserState.orderKey { return (TimelineBrowserOrder(rawValue: text) ?? .position).title }
            if key == TimelineBrowserState.timeKey { return (TimelineBrowserTime(rawValue: text) ?? .time).title }
            if key == "generator.speech.voice" { return text.isEmpty ? "System default" : SpeechVoiceCatalog.name(for: text) ?? "Selected voice unavailable" }
            if key == "generator.speech.intonation" { return (SpeechIntonation(rawValue: text) ?? .natural).title }
            if key == "generator.speech.punctuation", let mode = SpeechPunctuationMode(rawValue: text) { return mode.title }
            if key == "defaults.noise.highCut" && text.isEmpty { return "Half the sample rate" }
            if key == "defaults.noise.seed" && text.isEmpty { return "Random each time" }
            if key == "pausedWindMode", let mode = PausedWindMode(rawValue: text) { return mode.title }
            if key == "followPlayhead", let mode = FollowPlayhead(rawValue: text) { return mode.title }
            if key == "newProjectTemplate", text.isEmpty { return "Empty project" }
            if (key == "playbackDevice" || key == "monitorDevice") && text.isEmpty { return "Follow Mac output" }
            if key.hasPrefix("effect.start.") {
                if text.hasPrefix("preset.") { return String(text.dropFirst("preset.".count)) }
                return text == "last" ? "Last applied values" : "Factory default"
            }
            if key == "launchAction" {
                return ["sound": "New sound", "project": "New project", "open": "Open a file", "none": "No document"][text] ?? text
            }
            if key == "initialEditorFocus" { return text == "first" ? "First available control" : "Editor" }
            if key == "newM4AEncoding" { return text == "alac" ? "Apple Lossless" : "AAC" }
            return text
        }
        if ["scratchFolder", "takesFolder", "exportOutputFolder"].contains(key) {
            // A working-folder preference is a security-scoped bookmark. Display its
            // resolved location when possible and use the default wording if there is no
            // bookmark.
            guard let bookmark = value as? Data else { return "Application default" }
            return URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path ?? "Selected folder"
        }
        if key == "recordingInput" || key == "projectRecordingInput" || key == "dictationInput" {
            guard let data = value as? Data, let route = try? JSONDecoder().decode(RecordingRoute.self, from: data) else { return "Choose when recording" }
            let source: String
            switch route.source {
            case .application(let id), .device(let id): source = id
            case .system: source = "Mac audio"
            case .role: source = "Project input role"
            }
            // Validate the stored channel count and offset before formatting the range.
            // Malformed data must not overflow the last channel index.
            guard route.channels > 0, route.firstChannel >= 0, route.firstChannel <= Int.max - route.channels else { return "Unavailable input" }
            let first = route.firstChannel + 1
            let channel = route.channels == 1 ? "channel \(first)" : "channels \(first) to \(route.firstChannel + route.channels)"
            return source + ", " + channel
        }
        if key == "recordingOffsets" {
            guard let offsets = value as? [String: Int], !offsets.isEmpty else { return "0 frames" }
            return offsets.keys.sorted().map { "\($0), \(offsets[$0, default: 0]) frames" }.joined(separator: ". ")
        }
        return "Default"
    }
}
