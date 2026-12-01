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

    // A dependent control can be absent from the view. Return the control or section that
    // can make it reachable.
    static func fallback(for key: String) -> String? {
        switch key {
        case "defaults.tone.pulseWidth", "defaults.tone.harmonics": return "defaults.tone.wave"
        case "defaults.tone.endFrequency": return "defaults.tone.sweep"
        case "defaults.noise.spectrum": return "defaults.noise.color"
        case "generator.speech.list", "generator.speech.punctuationPhrasing": return "generator.speech.punctuation"
        case "snapMarkersToZero": return "Snap waveform markers to the nearest zero crossing"
        case "markerPreviewSeconds": return "Marker preview (seconds)"
        case "markerColour": return "Selection markers"
        case "announceTimes": return "Include times when setting markers"
        case "cutPreviewBefore", "cutPreviewAfter": return "cutPreviewLinked"
        case "openingZoomSeconds": return "openingZoomCustom"
        case "spokenPrecision": return "Spoken positions"
        case "spokenFieldOrder": return "spoken.order.time.down"
        case "playbackPair": return "playbackDevice"
        case "monitorPair": return "monitorDevice"
        case "timelineEditAllTracks": return "editing.selectAllTracksOnOpen"
        default: break
        }
        for command: EditorCommand in [.playOne, .playTwo, .playThree] where key == command.rawValue + "Repeats" {
            return "transport.repeatCount." + command.rawValue
        }
        for distance: NavigationDistance in [.seek, .skip, .fineEdge, .coarseEdge] {
            if distance.units.contains(where: { key == distance.key($0) }) { return distance.unitKey }
        }
        for state in SpeechTransport.allCases {
            if let event = SpeechEvent.allCases.first(where: { $0.key(state) == key }) { return event.rawValue }
        }
        return nil
    }
}
