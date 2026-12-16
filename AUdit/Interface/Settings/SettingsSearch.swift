import AppKit

extension SettingEntry {
    /// These labels use the same group names as the visible forms. A
    /// control in an untitled group needs only the pane name.
    var subsection: String? {
        switch pane {
        case .general:
            return key.hasPrefix("warnAbout") ? "Warnings" : nil
        case .editing:
            if key.hasPrefix("sample.") { return "Sample Editor" }
            if key.hasPrefix("pointer.") { return "Mouse and trackpad" }
            if key.hasPrefix("postEdit.") { return "After editing" }
            if key.hasPrefix("fade.") { return "Fades and overlaps" }
            if key.hasPrefix("commandPalette") { return "Run Command" }
            if key.hasPrefix("snap.") { return "Snapping while dragging" }
            if key.lowercased().contains("previewrange") { return "Preview range" }
            return nil
        case .display:
            if key.hasPrefix("spectrum.") { return "Spectrogram" }
            if key.hasPrefix("ruler.") || key.hasPrefix("guide.") { return "Rulers and guides" }
            if key == WaveformWindowLayout.toolbar { return "Saved layouts on this Mac" }
            if key.hasPrefix("layout.") || ["showSelectionControls", "showEditorTransport"].contains(key) { return "Window layout" }
            if ["markerColour", "finishMarkerColour", "markerWidth", "waveformColour", "selectionColour"].contains(key) {
                return "Waveform and selection"
            }
            if key.hasPrefix("meter") { return "Level meters" }
            if key.hasPrefix("editor.") { return "Editor legibility" }
            return nil
        case .transport:
            if key.hasPrefix("audition.") { return "Audition context" }
            if key.hasPrefix("scrub.") { return "Ruler scrubbing" }
            if key == "recordButtonDictation" { return "Recording" }
            if key.hasPrefix("transport.") { return "Playback" }
            return "Navigation"
        case .recording:
            if key.hasPrefix("take") { return "Take files" }
            if [InputCalibration.key, InputCalibration.offsetKey, "recordingOffsets"].contains(key) { return "Input timing correction" }
            if [QuickRecordingPresets.menuBarKey, QuickRecordingPresets.libraryKey].contains(key) { return "Quick Recording" }
            if ["recordCountIn", "recordTempo", "recordPreRoll", RecordingLeadIn.countdownKey].contains(key) { return "Before recording" }
            if ["recordingInput", "dictationInput", "projectRecordingInput", "projectRecordingOwnInput", "monitorNewTracks"].contains(key) { return "Preferred inputs" }
            return "Input warnings"
        case .devices:
            if ["playbackRole", "playbackPair", "playbackDevice"].contains(key) { return "Playback" }
            if ["monitorRole", "monitorPair", "monitorDevice"].contains(key) { return "Input monitoring" }
            return key.hasPrefix("equipment") ? nil : "Output behaviour"
        case .storage:
            if [WorkPrivacy.commands, WorkPrivacy.analysis].contains(key) { return "Privacy" }
            if ["scratchFolder", "takesFolder", "minimumRecordingSpaceMB"].contains(key) { return "Working storage" }
            if key == WaveformSession.preference { return "Waveform sessions" }
            return ["recoveryDelay", "archivedTakeRetention"].contains(key) ? "Recovery" : "Local storage"
        case .files:
            if encoder != nil { return "Default encoder options" }
            if deliveryFormat != nil { return "Delivery specification" }
            if key == ExportSetup.key { return "Export setups" }
            if key == ProjectListeningPreview.preferenceKey { return "Project packages" }
            if key == "newM4AEncoding" { return "New documents" }
            return key.hasPrefix("exchange.") ? "Timeline interchange" : "Multiple-format exports"
        case .effects:
            if key.hasPrefix("effect.start.") { return "Starting values" }
            if key.lowercased().contains("plugin") { return "Plug-ins" }
            return nil
        case .analysis:
            if key.hasPrefix("timing.") { return "Align Recording and Restore Speed" }
            if key.hasPrefix("caption.") { return "Caption delivery" }
            if key.hasPrefix("analysis.lead") || key == "analysis.dialogueFocus" { return "Finding auditions" }
            if key.hasPrefix("analysis.sound") || key.hasPrefix("analysis.topic") || key == "analysis.takeWords" { return "Search and repeated takes" }
            if key.hasPrefix("analysis.quality") || key.hasPrefix("quality.") { return "Recording quality" }
            if key == "analysis.paneBelowEditor" || key == "analysis.highlightFinding" { return "Editor pane" }
            return nil
        case .accessibility:
            if key.hasPrefix("spoken") || key == "announceTimes" { return "Spoken position" }
            if key.hasPrefix("editStatus") || key == HelpTags.preference { return "Help and edit status" }
            if key == "waveActivityDB" { return "Waveform description" }
            return "VoiceOver announcements"
        case .templates:
            if key.hasPrefix("trackHeader.") { return "Track headers" }
            if key.hasPrefix("newTrack.") { return "New tracks and clips" }
            if key.hasPrefix("newSound") { return "New sounds" }
            if key.hasPrefix("newProject") { return "New projects" }
            return nil
        case .generators: return "Starting values"
        case .shortcuts: return nil
        }
    }

    var location: String { [pane.title, subsection].compactMap { $0 }.joined(separator: " → ") }

    var searchTerms: String {
        var words = [label, key, location, keywords]
        if ["playbackDevice", "monitorDevice", "recordingInput", "dictationInput", "projectRecordingInput"].contains(key) {
            words.append("missing unavailable disconnected interface hardware device audio routing")
        }
        if key == "closeGapAfterDelete" { words.append("ripple delete remove close gap") }
        if key == "recordCountIn" { words.append("countin metronome click beats") }
        if key == "scratchFolder" { words.append("temporary files disk working drive space") }
        if key == "takeName" || key == "exportPathPattern" { words.append("filename file name") }
        if key == CommandPalette.showUnavailableKey { words.append("disabled dimmed") }
        if key == "meterStyle" { words.append("true peak sample loudness RMS") }
        if key == WorkPrivacy.analysis { words.append("review privacy retain") }
        return words.joined(separator: " ").lowercased()
    }
}

extension SettingsNavigation {
    /// Keep each window's offsets in memory. A saved offset is relative to
    /// the top so it works in both flipped forms and native table views.
    var paneScrollView: NSScrollView? {
        guard let root = window?.contentView else { return nil }
        func search(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.bounds.width > 300, !scroll.isHiddenOrHasHiddenAncestor {
                return scroll
            }
            for child in view.subviews {
                if let result = search(child) { return result }
            }
            return nil
        }
        return search(root)
    }

    func retainPosition() {
        guard let scroll = paneScrollView, let content = scroll.documentView else { return }
        let clip = scroll.contentView
        let offset = content.isFlipped ? clip.bounds.minY : content.bounds.maxY - clip.bounds.maxY
        offsets[pane] = max(0, offset)
    }

    func restorePosition() {
        guard let offset = offsets[pane], let scroll = paneScrollView, let content = scroll.documentView else { return }
        let clip = scroll.contentView
        let maximum = max(0, content.bounds.height - clip.bounds.height)
        let distance = min(offset, maximum)
        clip.scroll(to: .init(x: clip.bounds.minX, y: content.isFlipped ? distance : maximum - distance))
        scroll.reflectScrolledClipView(clip)
    }

    func move(from current: SettingsPane, by amount: Int) -> SettingsPane {
        guard let index = panes.firstIndex(of: current), panes.indices.contains(index + amount) else { return current }
        let destination = panes[index + amount]
        show(destination)
        return destination
    }
}
