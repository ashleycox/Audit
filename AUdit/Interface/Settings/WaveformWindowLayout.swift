import AppKit

/// String values preserve the format used by previously saved document layouts.
struct WaveformWindowLayout: Codable {
    var preferences: [String: String]
    var toolbarItems: [String]?
    var size: CGSize?
    private var version: Int?

    // Keep physical window geometry in the reusable Mac library only.
    // The project stores resolved display choices, never the screen position.
    static let overview = "layout.projectOverview"
    static let inspector = "layout.projectInspector"
    static let analysis = "layout.analysisPane"
    static let toolbar = "layout.toolbarItems"
    static let headers = ["trackHeader.mute", "trackHeader.solo", "trackHeader.arm", "trackHeader.settings", "trackHeader.meter"]

    @MainActor private static func controls(in defaults: UserDefaults) -> [SettingEntry] {
        SettingEntry.catalogue(in: defaults).filter { entry in
            guard !ProjectPreferenceSchema.shared.contains(entry.key) else { return false }
            return entry.pane == .display && entry.key != toolbar || headers.contains(entry.key) || entry.key == "newTrack.headers"
        }
    }

    static func restoreControls(in defaults: UserDefaults) {
        defaults.set("bottom", forKey: "transportLayout")
        for key in headers + ["showSelectionControls", "showEditorTransport", "showOverview", "showMeter", overview,
                              "newTrack.headers", "layout.projectControls"] {
            defaults.set(true, forKey: key)
        }
    }

    private static let keys = ["channelArrangement", "rulerUnits", "amplitudeRuler", "markerColour", "meterStyle", "waveformColour", "selectionColour", "transportLayout", "followPlayhead", "finishMarkerColour",
                               EditorDisplay.Key.textSize, EditorDisplay.Key.transportLabels]
    private static let numbers = ["markerWidth", "overviewHeight", "meterFloor", "meterHoldSeconds", "openingZoomSeconds"]
    private static let switches = ["showOverview": true, "showMeter": true, "showEditorTransport": true, "showSelectionControls": true, "openingZoomCustom": false, "meterResetWhenStopped": false,
                                   EditorDisplay.Key.strongGuides: false, EditorDisplay.Key.channelPatterns: false,
                                   EditorDisplay.Key.numericMeters: false, EditorDisplay.Key.clippingIndicator: true]

    @MainActor init(defaults: UserDefaults, window: NSWindow? = nil) {
        version = 2
        preferences = [:]
        // Capture values even when never written. Otherwise a named layout
        // silently changes whenever the receiving project has another default.
        for entry in Self.controls(in: defaults) {
            if let value = defaults.object(forKey: entry.key) ?? entry.factory {
                if entry.factory is Bool, let flag = value as? Bool { preferences[entry.key] = String(flag) }
                else if let number = value as? NSNumber { preferences[entry.key] = number.stringValue }
                else if let text = value as? String { preferences[entry.key] = text }
            }
        }
        if let document = window?.windowController?.document as? NSDocument {
            preferences[Self.analysis] = String(AnalysisWindows.paneIsOpen(document))
            if let timeline = document.activeTimeline {
                preferences[Self.overview] = String(timeline.panels.overview)
                preferences[Self.inspector] = String(timeline.panels.inspector != .closed)
                preferences["newTrack.headers"] = String(timeline.trackHeadersVisible)
            }
        }
        toolbarItems = window?.toolbar?.itemIdentifiers.map(\.rawValue)
        size = window?.frame.size
    }

    // Restore persisted view preferences and, when a window is supplied, apply the window-
    // specific parts of the saved layout.
    @MainActor func apply(to defaults: UserDefaults, window: NSWindow? = nil) {
        if version == 2 {
            for entry in Self.controls(in: defaults) {
                guard let raw = preferences[entry.key] else { continue }
                switch entry.factory {
                case is Bool: if let flag = Bool(raw) { defaults.set(flag, forKey: entry.key) }
                case is Int:
                    // A whole-number initial value does not require an
                    // integer step. Opening zoom also accepts fractions.
                    if let value = Int(raw) { defaults.set(value, forKey: entry.key) }
                    else if let value = Double(raw), value.isFinite { defaults.set(value, forKey: entry.key) }
                case is Double: if let value = Double(raw), value.isFinite { defaults.set(value, forKey: entry.key) }
                case is String: defaults.set(raw, forKey: entry.key)
                default: break
                }
            }
        } else if version == nil {
            applyLegacy(to: defaults)
        } else { return }

        if let toolbarItems, let encoded = try? JSONEncoder().encode(toolbarItems) { defaults.set(encoded, forKey: Self.toolbar) }
        guard let window else { return }
        Self.applyPanels(in: window, defaults: defaults)
        if let size, let bounds = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame,
           size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 {
            let minimum = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).size
            let width = min(bounds.width, max(minimum.width, size.width))
            let height = min(bounds.height, max(minimum.height, size.height))
            let x = min(max(window.frame.minX, bounds.minX), bounds.maxX - width)
            let y = min(max(window.frame.maxY - height, bounds.minY), bounds.maxY - height)
            window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        }
    }

    // A detached inspector opens docked on another display. Do not bring an
    // analysis browser forward or steal the user's initial keyboard focus.
    @MainActor static func applyPanels(in window: NSWindow, defaults: UserDefaults) {
        let document = window.windowController?.document as? NSDocument
        if let timeline = document?.activeTimeline {
            if let expanded = defaults.object(forKey: "newTrack.headers") as? Bool {
                timeline.trackHeadersVisible = expanded
            }
            if let shown = defaults.object(forKey: overview) as? Bool { timeline.panels.overview = shown }
            if let shown = defaults.object(forKey: inspector) as? Bool {
                timeline.panels.present(shown ? .beside : .closed, in: timeline)
            }
        }
        if let document, let shown = defaults.object(forKey: analysis) as? Bool, shown != AnalysisWindows.paneIsOpen(document) {
            if shown { document.analysisPresentation?.pane = AnalysisWindows.model(document) }
            else { AnalysisWindows.perform(.toggleAnalysisPane, document: document) }
        }
        if let data = defaults.data(forKey: toolbar), let items = try? JSONDecoder().decode([String].self, from: data),
           let bar = window.toolbar, let allowed = bar.delegate?.toolbarAllowedItemIdentifiers?(bar) {
            var seen = Set<NSToolbarItem.Identifier>()
            let identifiers = items.map { NSToolbarItem.Identifier($0) }.filter {
                allowed.contains($0) && ($0 == .space || $0 == .flexibleSpace || seen.insert($0).inserted)
            }
            if document?.activeTimeline != nil { bar.autosavesConfiguration = false }
            if !identifiers.isEmpty || items.isEmpty { bar.itemIdentifiers = identifiers }
        }
    }

    @MainActor private func applyLegacy(to defaults: UserDefaults) {
        for key in Self.keys {
            if let value = preferences[key] { defaults.set(value, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
        for (key, fallback) in Self.switches { defaults.set(preferences[key].flatMap(Bool.init) ?? fallback, forKey: key) }
        for key in Self.numbers {
            if let raw = preferences[key], let value = Double(raw), value.isFinite { defaults.set(value, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
    }
}
