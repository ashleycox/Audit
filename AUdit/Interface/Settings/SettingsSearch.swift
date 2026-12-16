import AppKit

extension SettingEntry {
    /// These labels use the same group names as the visible forms. A
    /// control in an untitled group needs only the pane name.
    var subsection: String? {
        if let group { return group.title }
        switch pane {
        case .general:
            if ["recoveryDelay", "archivedTakeRetention"].contains(key) { return "Recovery" }
            return key.hasPrefix("warnAbout") ? "Warnings" : nil
        case .editing: return key.hasPrefix("navigation.") ? "Selection edges" : nil
        case .display:
            return ["markerColour", "finishMarkerColour", "markerWidth", "waveformColour", "selectionColour"].contains(key)
                ? "Waveform and selection" : nil
        case .transport: return key.hasPrefix("transport.") || key.hasPrefix("play") ? "Playback" : "Navigation"
        case .recording:
            if ["recordCountIn", "recordTempo", "recordPreRoll", RecordingLeadIn.countdownKey].contains(key) { return "Before recording" }
            if ["recordingInput", "dictationInput", "projectRecordingInput", "projectRecordingOwnInput"].contains(key) { return "Preferred inputs" }
            if ["recordWithoutMonitor", "recordAvailableInputs", "monitorNewTracks"].contains(key) { return "Monitoring" }
            return "Input warnings"
        case .devices:
            if key == PlaybackChannelMode.key { return "Listening" }
            if key.hasPrefix("monitor") { return "Monitor input" }
            return "Playback"
        case .storage:
            if key == WaveformSession.preference { return "Waveform sessions" }
            return "Working storage"
        case .files:
            if encoder != nil { return "Default encoder options" }
            if deliveryFormat != nil { return "Delivery specification" }
            return key == "newM4AEncoding" ? "New documents" : "Multiple-format exports"
        case .effects: return "Effect preview"
        case .analysis:
            if key == "analysis.announceResults" || key == "analysis.paneBelowEditor" || key == "analysis.highlightFinding" { return "Editor pane" }
            return "Analysis recipes"
        case .accessibility: return "Help and edit status"
        case .templates: return key.hasPrefix("newSound") ? "New sounds" : "New projects"
        case .generators: return "Starting values"
        case .shortcuts: return nil
        }
    }

    var location: String {
        guard let subsection, subsection != pane.title else { return pane.path }
        return pane.path + " → " + subsection
    }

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
    // Use the detail controller, not a width heuristic that can match the
    // sidebar or an embedded table after the split divider has moved.
    var detailView: NSView? {
        (window?.contentViewController as? NSSplitViewController)?.splitViewItems.last?.viewController.view
    }

    var entries: [SettingEntry] {
        _ = revision
        return SettingEntry.catalogue(in: defaults).filter { includes($0) }
    }

    var filtering: Bool { changedOnly || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var results: [SettingEntry] {
        matches(for: query) { !changedOnly || ($0.isValue && changed($0)) }
    }

    /// Search and Compare use the same names and ordering. First apply
    /// the window-specific filter so an excluded alias can never win.
    func matches(for query: String, including include: (SettingEntry) -> Bool) -> [SettingEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches = entries.filter { (term.isEmpty || $0.matches(term)) && include($0) }
        guard !term.isEmpty else { return matches }
        // A literal field name should beat an alias on a different pane.
        // Keep the original catalogue order within each rank.
        var exact = [SettingEntry](), prefixes = [SettingEntry](), others = [SettingEntry]()
        for entry in matches {
            let name = entry.label.lowercased()
            if name == term { exact.append(entry) }
            else if name.hasPrefix(term) { prefixes.append(entry) }
            else { others.append(entry) }
        }
        return exact + prefixes + others
    }

    /// Keep each window's offsets in memory. A saved offset is relative to
    /// the top so it works in both flipped forms and native table views.
    var paneScrollView: NSScrollView? {
        guard let root = detailView else { return nil }
        func search(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, !scroll.isHiddenOrHasHiddenAncestor {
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
}
