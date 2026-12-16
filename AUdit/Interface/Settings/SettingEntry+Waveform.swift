import Foundation

@MainActor extension SettingEntry {
    static func waveformEntries(in defaults: UserDefaults) -> [Self] {
        var entries: [Self] = []
        func add(_ pane: SettingsPane, _ key: String, _ title: String, _ factory: Any, _ aliases: String = "") {
            entries.append(Self(pane: pane, key: key, label: title, factory: factory, keywords: aliases))
        }
        for target in SnapControl.allCases {
            if target != .waveform {
                add(.editing, target.key, target.title, target.enabled, "snap pointer drag")
            }
            add(.editing, target.key + ".radius", target.radiusLabel, target.radius, "snap tolerance points pointer")
        }
        add(.editing, "snap.gridMS", "Grid interval (ms)", 100.0, "snap time")
        add(.editing, "snap.priority", "Snap priority", EditSnap.Priority.automatic.rawValue)
        add(.editing, "pointer.zoomAnchor", "Pinch to zoom about", PointerPolicy.Anchor.pointer.rawValue)
        add(.editing, "pointer.selectedDrag", "Drag inside a selection", PointerPolicy.Drag.select.rawValue)
        add(.editing, "pointer.dragThreshold", "Drag threshold", 0.0, "sensitivity points")
        add(.editing, "pointer.edgeSpeed", "Edge scrolling speed", 1.0, "drag")
        add(.editing, "pointer.reverseScroll", "Reverse horizontal scrolling", false, "mouse trackpad")
        for (name, suffix, duration, power) in [("Crossfade Clipboard", "clipboard", 1.0, true),
                                                     ("Blend at Bracket", "bracket", 0.01, true),
                                                     ("Crossfade at Cut", "timeline", 0.01, false)] {
            add(.editing, "fade." + suffix + "Overlap", name + " (seconds)", duration, "overlap")
            add(.editing, "fade." + suffix + "Power", name + " curve", power, "equal gain power")
        }
        for (name, suffix) in [("Fade in", "in"), ("Fade out", "out")] {
            add(.editing, "fade." + suffix, name + " (seconds)", 0.0, "duration")
            add(.editing, "fade.log" + suffix.capitalized, name + " curve", false, "linear logarithmic decibels amplitude")
        }
        add(.editing, "fade.shorten", "If the overlap is too short", true, "shorten maximum available")
        for family in PostEditFamily.allCases {
            add(.editing, family.key, family.title, PostEditFamily.Rule.standard.rawValue, "after edit selection cursor join")
        }
        return entries
    }
}
