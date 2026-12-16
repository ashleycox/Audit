import AppKit

enum SettingsFocus {
    /// A SwiftUI picker's accessibility element and its native keyboard target are distinct.
    @MainActor static func focus(_ element: AnyObject, in window: NSWindow) -> Bool {
        if AUditControlString(element, "AXRole") == NSAccessibility.Role.popUpButton.rawValue, let content = window.contentView {
            window.recalculateKeyViewLoop()
            // Use screen geometry to associate a hosted pop-up accessibility element with
            // its native key view. Allow a point of tolerance for coordinate conversion.
            let target = AUditControlFrame(element)
            var candidate = content.nextKeyView
            var visited = Set<ObjectIdentifier>()
            while let view = candidate, visited.insert(ObjectIdentifier(view)).inserted {
                candidate = view.nextKeyView
                guard view.acceptsFirstResponder, !view.isHiddenOrHasHiddenAncestor, view.isDescendant(of: content) else { continue }
                let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
                guard abs(frame.minX - target.minX) <= 1, abs(frame.minY - target.minY) <= 1,
                      abs(frame.width - target.width) <= 1, abs(frame.height - target.height) <= 1 else { continue }
                if window.makeFirstResponder(view) { return true }
            }
        }
        return InterfaceShortcuts.focus(element, in: window)
    }

    /// Some controls deliberately keep a shortcut ID older than their
    /// storage key. Resolve those aliases without changing assigned keys.
    @MainActor static func alias(for entry: SettingEntry) -> String? {
        let key = entry.key
        if let format = entry.encoder {
            if let option = entry.option { return option.id }
            switch format {
            case .wave, .aiff, .alac: return "encoder.sampleFormat"
            case .flac: return "encoder.flac.compression"
            case .mp3: return "encoder.mp3.mode"
            case .aac, .opus, .vorbis: return "encoder.bitrate"
            }
        }
        switch key {
        case "takesFolder", "scratchFolder", "exportOutputFolder": return key + ".choose"
        case "shortcutLibrary.v1": return "shortcuts.preset"
        case SavedAnalysisRecipe.key: return SavedAnalysisRecipe.selectedKey
        case EquipmentRole.localKey: return EquipmentRole.libraryKey
        case ExportSetup.key: return SettingsGroup.exportSetups.shortcutID
        case QuickRecordingPresets.libraryKey: return "quickRecording.newPreset"
        case "generator.speech.intendedName", SpeechVoicePlan.key: return "generator.speech.voice"
        case let key where key.hasPrefix("plugin.editor."): return "plugin.perEffect"
        case "snapMarkersToZero": return "Snap waveform markers to the nearest zero crossing"
        case "markerPreviewSeconds": return "Marker preview (seconds)"
        case "markerColour": return "Selection markers"
        case "announceTimes": return "Include times when setting markers"
        case "spokenFieldOrder": return "spoken.order.time.down"
        case "playbackPair": return "playbackDevice"
        case "monitorPair": return "monitorDevice"
        case "timelineEditAllTracks": return "editing.selectAllTracksOnOpen"
        default: break
        }
        for command: EditorCommand in [.playOne, .playTwo, .playThree] where key == command.rawValue + "Repeats" {
            return "transport.repeatCount." + command.rawValue
        }
        for state in SpeechTransport.allCases {
            if let event = SpeechEvent.allCases.first(where: { $0.key(state) == key }) { return event.rawValue }
        }
        return nil
    }
}

extension SettingsNavigation {
    /// Search the detail only. An identically named row in the sidebar
    /// must never win against the control itself. Keep labels as a final
    /// fallback for embedded native controls with no stable identifier.
    func focus(_ entry: SettingEntry, in window: NSWindow) {
        guard let view = detailView else { return }
        let target = entry.prerequisite(in: defaults)?.id ?? entry.key
        let alias = target == entry.key ? SettingsFocus.alias(for: entry) : nil
        var queue: [Any] = [view]
        var visited = Set<ObjectIdentifier>()
        var alternate: AnyObject?
        var labelled: AnyObject?
        var header: AnyObject?
        let groupID = entry.group?.shortcutID

        func activate(_ item: AnyObject) -> Bool {
            _ = AUditPerformAccessibilityAction(item, "AXScrollToVisible")
            return SettingsFocus.focus(item, in: window)
        }

        // A hosted tree can lead back to its container. Visit each
        // element once and retain the array so identities stay valid.
        var index = 0
        while index < queue.count {
            let item = queue[index] as AnyObject
            index += 1
            guard visited.insert(ObjectIdentifier(item)).inserted else { continue }
            queue.append(contentsOf: AUditControlChildren(item))
            guard AUditControlEnabled(item) else { continue }
            let id = AUditControlString(item, "AXIdentifier")
            if id == target, activate(item) { return }
            if let groupID, id == groupID { header = item }
            let label = AUditControlString(item, "AXDescription")
            if let alias, id == alias || label == alias { alternate = item }
            if target == entry.key, label.localizedCaseInsensitiveCompare(entry.label) == .orderedSame {
                labelled = item
            }
        }
        for item in [alternate, labelled, header].compactMap({ $0 }) {
            if activate(item) { return }
        }
    }
}
