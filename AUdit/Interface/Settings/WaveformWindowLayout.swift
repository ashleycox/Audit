import AppKit

/// String values preserve the format used by previously saved document layouts.
struct WaveformWindowLayout: Codable {
    var preferences: [String: String]
    var toolbarItems: [String]?
    var size: CGSize?

    private static let keys = ["channelArrangement", "rulerUnits", "amplitudeRuler", "markerColour", "meterStyle", "waveformColour", "selectionColour", "transportLayout", "followPlayhead", "finishMarkerColour",
                               EditorDisplay.Key.textSize, EditorDisplay.Key.transportLabels]
    private static let numbers = ["markerWidth", "overviewHeight", "meterFloor", "meterHoldSeconds", "openingZoomSeconds"]
    private static let switches = ["showOverview": true, "showMeter": true, "showEditorTransport": true, "showSelectionControls": true, "openingZoomCustom": false, "meterResetWhenStopped": false,
                                   EditorDisplay.Key.strongGuides: false, EditorDisplay.Key.channelPatterns: false,
                                   EditorDisplay.Key.numericMeters: false, EditorDisplay.Key.clippingIndicator: true]

    @MainActor init(defaults: UserDefaults, window: NSWindow? = nil) {
        let values = Dictionary(uniqueKeysWithValues: Self.keys.compactMap { key in defaults.string(forKey: key).map { (key, $0) } })
        preferences = values
        toolbarItems = window?.toolbar?.itemIdentifiers.map(\.rawValue)
        size = window?.frame.size
        for (key, fallback) in Self.switches { preferences[key] = String(defaults.object(forKey: key) as? Bool ?? fallback) }
        for key in Self.numbers { preferences[key] = defaults.string(forKey: key) }
    }

    // Restore persisted view preferences and, when a window is supplied, apply the window-
    // specific parts of the saved layout.
    @MainActor func apply(to defaults: UserDefaults, window: NSWindow? = nil) {
        for key in Self.keys {
            if let value = preferences[key] { defaults.set(value, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
        for (key, fallback) in Self.switches { defaults.set(preferences[key].flatMap(Bool.init) ?? fallback, forKey: key) }
        for key in Self.numbers {
            if let raw = preferences[key], let value = Double(raw), value.isFinite { defaults.set(value, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
        if let window {
            if let items = toolbarItems, let toolbar = window.toolbar,
               let allowed = toolbar.delegate?.toolbarAllowedItemIdentifiers?(toolbar) {
                toolbar.itemIdentifiers = items.map { NSToolbarItem.Identifier($0) }.filter(allowed.contains)
            }
            if let size, size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 {
                let frame = NSRect(origin: window.frame.origin, size: size)
                window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true)
            }
        }
    }
}
