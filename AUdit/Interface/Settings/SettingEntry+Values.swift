import Foundation

extension SettingEntry {
    // Render the preference using its pane's vocabulary and units. Some displayed choices
    // depend on multiple persisted values, so a raw defaults value can be misleading.
    func summary(in defaults: UserDefaults, shortcuts: ShortcutStore) -> String? {
        if encoder != nil, option == nil { return nil }
        if key == "generator.speech.manageVoices" { return "Opens voice settings in macOS." }
        if key == SpeechPunctuationPreset.storageKey {
            let count = SpeechPunctuationPreset.load(defaults: defaults).count
            return count == 1 ? "1 saved list" : "\(count.formatted()) saved lists"
        }
        let current = value(in: defaults, shortcuts: shortcuts)
        let initial = value(in: nil, shortcuts: shortcuts)
        let instruction = prerequisite(in: defaults)?.message
        let values = current == initial ? current : current + " (default " + initial + ")"
        return [values, instruction].compactMap { $0 }.joined(separator: ". ")
    }

    /// Each signal stores its own style even while its controls are hidden
    /// behind "Use source settings". Compare should describe the stored
    /// values that become active when the signal is unlinked.
    var meterStyleKey: String? {
        guard key.hasPrefix("meter") else { return nil }
        return MeterProfile.Signal.profile(for: key).key("meterStyle")
    }

    func display(_ value: Any?, meterStyle: MeterProfile.Style? = nil) -> String {
        if key == SavedAnalysisRecipe.key {
            let names = SavedAnalysisRecipe.decode(value as? Data).map(\.name)
            return names.isEmpty ? "No recipes" : names.joined(separator: ", ")
        }
        if key == EquipmentRole.libraryKey {
            guard let data = value as? Data else { return "No roles" }
            guard let roles = try? JSONDecoder().decode([EquipmentRole].self, from: data) else { return "Unavailable" }
            return roles.isEmpty ? "No roles" : roles.map(\.name).joined(separator: ", ")
        }
        if key == EquipmentRole.localKey {
            guard let data = value as? Data else { return "No assignments" }
            guard let assignments = try? JSONDecoder().decode(EquipmentRole.Bindings.self, from: data) else { return "Unavailable" }
            let count = assignments.routes.count
            let summary = count == 1 ? "1 assignment" : "\(count) assignments"
            return assignments.verifiedMonitor == nil ? summary : summary + ", monitor output confirmed"
        }
        if key == InputCalibration.key {
            guard let data = value as? Data else { return "No corrections" }
            guard let rows = try? JSONDecoder().decode([InputCalibration].self, from: data) else { return "Unavailable" }
            return rows.count == 1 ? "1 correction" : "\(rows.count) corrections"
        }
        if key == ExportSetup.key {
            guard let data = value as? Data, let setups = try? ExportSetup.decode(data) else { return "Unavailable" }
            return setups.isEmpty ? "No setups" : setups.map { $0.name + " · " + $0.description }.joined(separator: "\n")
        }
        if key == WaveformWindowLayout.toolbar {
            guard let data = value as? Data, let items = try? JSONDecoder().decode([String].self, from: data) else { return "Default toolbar" }
            return items.compactMap { EditorCommand(rawValue: $0)?.title }.joined(separator: ", ")
        }
        if let number = value as? NSNumber {
            if key.hasSuffix("meterRelative") {
                // A standalone transfer row may not include a style.
                return meterStyle?.unitsLabel(relative: number.boolValue) ?? (number.boolValue ? "Relative to reference" : "Absolute")
            }
            if let meterStyle, key.hasSuffix("meterReference") || key.hasSuffix("meterFloor") {
                return "\(number.intValue) \(meterStyle.unit)"
            }
            if key.hasSuffix("meterAverageMS") { return "\(number.intValue) ms" }
            if key.hasSuffix("meterHoldSeconds") {
                if number.intValue == 0 { return "Until reset" }
                return number.intValue == 1 ? "1 second" : "\(number.intValue) seconds"
            }
            if key.hasPrefix("detection."), DetectionTool.allCases.contains(where: { $0.key("channel") == key }) {
                return "Channel \(number.intValue)"
            }
            // Some two-choice pickers are backed by booleans. Report the
            // actual choice shown in the picker, including when resetting.
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                let yes = number.boolValue
                switch key {
                case "fade.logIn", "fade.logOut": return yes ? "Linear decibels" : "Linear amplitude"
                case "fade.clipboardPower", "fade.timelinePower", "fade.bracketPower": return yes ? "Equal power" : "Equal gain"
                case "fade.shorten": return yes ? "Use available audio" : "Require a shorter value"
                case "spectrum.logarithmic": return yes ? "Logarithmic" : "Linear"
                default: return yes ? "On" : "Off"
                }
            }
            switch key {
            case NavigationDistance.fineEdge.key(.interval):
                return (NudgeInterval(rawValue: Int(exactly: number.doubleValue) ?? 0) ?? .initial).title
            case "generator.speech.rate", "generator.speech.volume", "analysis.soundSimilarity", "analysis.topicSimilarity",
                 "pointer.edgeSpeed", "timing.confidence":
                return key == "pointer.edgeSpeed" && number.doubleValue == 0 ? "Off" : number.doubleValue.formatted(.percent)
            case "eventRetention", "analysisRetention", "sessionRetention", "archivedTakeRetention":
                return number.intValue == 0 ? "Indefinitely" : "\(number.intValue) days"
            case "overviewHeight", "newTrack.height", "markerWidth", "pointer.dragThreshold":
                if number.intValue == 0 { return key == "pointer.dragThreshold" ? "Standard" : "Automatic" }
                return number.intValue == 1 ? "1 point" : "\(number.intValue) points"
            case "rewindSpeed", "fastForwardSpeed", "scrub.limit": return number.doubleValue.formatted() + "×"
            case "spectrum.fft": return number.intValue == 0 ? "Automatic" : number.intValue.formatted() + " points"
            case "spectrum.overlap": return number.doubleValue < 0 ? "Automatic" : number.doubleValue.formatted() + "%"
            case "recordCountIn":
                if number.intValue == 0 { return "Off" }
                return number.intValue == 1 ? "1 beat" : "\(number.intValue) beats"
            case "recordTempo": return "\(number.intValue) beats per minute"
            case "newSoundRate", "newProjectRate": return number.intValue.formatted() + " Hz"
            case "playbackPair", "monitorPair":
                let first = number.intValue
                if first == 0 { return "Device layout" }
                guard first > 0, first < Int.max else { return "Unavailable channels" }
                return "\(first) and \(first + 1)"
            case "generator.speech.pitch": return number.doubleValue.formatted() + "×"
            default: break
            }
            switch (key, number.intValue) {
            case (PlaybackChannelMode.key, let mode): return (PlaybackChannelMode(rawValue: mode) ?? .stereo).title
            case ("snapReference", 0): return "First selected channel"
            case ("outputBufferFrames", 0): return "Device setting"
            case ("exchange.rate", 0): return "Project rate on export, 48000 Hz on import"
            case ("playOneRepeats", 0), ("playTwoRepeats", 0), ("playThreeRepeats", 0): return "Until stopped"
            case ("clippingRepeatSeconds", 0): return "Once until reset"
            case ("heldSeekSeconds", 0): return "First and final position"
            default: return number.doubleValue.formatted(.number.precision(.fractionLength(0...6)))
            }
        }
        if let text = value as? String {
            if key.hasPrefix("navigation."), key.hasSuffix(".unit"), let unit = NavigationUnit(rawValue: text) { return unit.title }
            if key.hasSuffix("meterStyle"), let style = MeterProfile.Style(rawValue: text) { return style.title }
            if key == "finishMarkerColour", text == "same" { return "Match start bracket" }
            if ["waveformColour", "selectionColour", "finishMarkerColour", "markerColour"].contains(key),
               let colour = WaveColour(rawValue: text) { return colour.title }
            if key == "newTrack.format" { return text == "mono" ? "Mono" : "Stereo" }
            if key == "exchange.format", let format = ProjectInterchange.Format(rawValue: text) { return format.title }
            if key == "channelArrangement" { return text == "stacked" ? "Stacked channels" : "Overlaid channels" }
            if key == "transportLayout" { return text == "side" ? "Right side" : text.capitalized }
            if key == "rulerUnits" || key == "ruler.secondary" {
                return ["frames": "Sample frames", "time": "Minutes and seconds"][text] ?? text.capitalized
            }
            if key == "amplitudeRuler" { return text == "db" ? "Decibels full scale" : text.capitalized }
            if key == SavedAnalysisRecipe.selectedKey, text.isEmpty { return "Current settings" }
            if key == "effectPreviewPosition" {
                return ["start": "Selection start", "playhead": "Playhead within selection", "end": "End of selection"][text] ?? text
            }
            if key == "pluginEditor" || key.hasPrefix("plugin.editor.") {
                return ["vendor": "Vendor interface", "parameters": "Labelled parameters", "default": "Use preferred editor"][text] ?? text
            }
            if key == "spokenTimeUnits" { return text == "frames" ? "Sample frames" : "Seconds" }
            if key == "spokenFieldOrder" { return SpokenField.ordered(text).map(\.title).joined(separator: ", ") }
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
            if key == DocumentLaunchAction.key { return (DocumentLaunchAction(rawValue: text) ?? .choice).title }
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
            guard let data = value as? Data else { return "No preference" }
            // The route validators guard the span before we convert it to one-based channel numbers.
            guard let route = try? JSONDecoder().decode(RecordingRoute.self, from: data),
                  key == "projectRecordingInput" ? route.validProjectConfiguration : route.validConfiguration
            else { return "Invalid input" }
            let source: String
            switch route.source {
            case .application(let id), .device(let id): source = id
            case .system: source = "Mac audio"
            case .role: source = "Project input role"
            }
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
