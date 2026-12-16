import Foundation

/// Register controls before opening their sheet. Row contents and
/// native picker choices are also available from live discovery.
@MainActor enum WaveformShortcutCatalogue {
    static var targets: Set<ShortcutTarget> {
        var controls = Set<ShortcutTarget>()
        func add(_ scope: String, _ id: String, _ title: String, _ verb: String = "Activate") {
            controls.insert(.init(kind: "control", context: scope, name: id, action: verb, label: title))
        }
        add("Waveform", "emptyEditor.addTrack", "Add Track")
        add("Multitrack", EmptyEditorActions.identifier(for: .record), EmptyEditorActions.label(for: .record))
        for command in [EditorCommand.openDocument, .record, .paste, .importCreate, .addMonoTrack, .addStereoTrack] {
            let scope = [.importCreate, .addMonoTrack, .addStereoTrack].contains(command) ? "Multitrack" : "Waveform"
            add(scope, EmptyEditorActions.identifier(for: command), EmptyEditorActions.label(for: command))
        }
        for scope in ["Waveform", "Multitrack"] {
            add(scope, "editorNotice.details", "Show or Hide Warning Details")
            add(scope, "editorNotice.dismiss", "Dismiss Warnings")
        }
        add("Multitrack", "meter.reset.track", "Reset Track Hold")
        add(WaveEffect.normalize.rawValue, "effectPeak.channels", "Peak ranking by channel")
        // Pre-register mono and stereo. Larger channel layouts contribute
        // their extra rows through live discovery, without a channel limit.
        for channel in 0..<2 {
            for scope in ["Waveform", "Control"] {
                add(scope, "meter.reset.source.\(channel)", "Reset Source Channel \(channel + 1) Hold")
            }
            for scope in ["Multitrack", MixerPanel.title] {
                add(scope, "meter.reset.master.\(channel)", channel == 0 ? "Reset Master Left Hold" : "Reset Master Right Hold")
            }
            for (verb, title) in [("copyTime", "Copy Time"), ("copyMaximum", "Copy Maximum")] {
                add(WaveEffect.normalize.rawValue, "effectPeak.channel.\(channel)." + verb, title + " for Channel \(channel + 1)")
            }
        }
        add(EditingSheetShortcuts.clipboards, "clipboards.clearSearch", "Clear Search")
        add(EditingSheetShortcuts.clipboards, "clipboards.search", "Search Clipboards", "Focus")
        add(EditingSheetShortcuts.clipboards, "clipboards.sort", "Sort by")
        add(EditingSheetShortcuts.clipboards, "clipboards.reveal", "Reveal")
        add("Specify Zoom", "waveform.zoom.density", "Frames per pixel", "Focus")
        add(TimelineCrossfadeSheet.scope, "crossfade.curve", "Curve")
        for (key, label) in [("target", "Mark"), ("earlier", "Earlier"), ("later", "Later"),
                             ("move", "Move"), ("restore", "Restore frame"), ("close", "Close")] {
            add("Waveform Marks", "waveform.marks." + key, label)
        }
        add("Waveform Marks", "waveform.marks.frame", "Frame", "Focus")
        for tool in [DetectionTool.find, .markers] {
            let scope = tool == .find ? "Find Audio from Playhead" : "Add Cues at Audio Onsets in Selection"
            for (key, label) in [("channels", "Channel rule"), ("channel", "Channel number"), ("listen", "Listen")] {
                add(scope, "waveform.find." + key, label)
            }
            for field in DetectionOptions.numbers where field.name != "threshold" && !(field.name == "gap" && tool == .markers) {
                add(scope, "waveform.find." + field.name, tool.label(field), "Focus")
            }
            for label in ["Previous", "Next"] { add(scope, label, label) }
            if tool == .find {
                add(scope, "waveform.find.condition", "Find")
                add(scope, "Select Match", "Select Match")
                add(scope, "waveform.find.go", "Go to Match")
            } else {
                add(scope, "waveform.find.count", "Count Markers")
            }
        }
        return controls
    }
}
