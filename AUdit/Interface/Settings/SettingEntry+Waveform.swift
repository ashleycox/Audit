import Foundation

@MainActor extension SettingEntry {
    static func waveformEntries(in defaults: UserDefaults) -> [Self] {
        var entries: [Self] = []
        func add(_ pane: SettingsPane, _ key: String, _ title: String, _ factory: Any, _ aliases: String = "") {
            entries.append(Self(pane: pane, key: key, label: title, factory: factory, keywords: aliases))
        }
        add(.display, "spectrum.fft", "FFT size", 0, "spectrogram automatic")
        add(.display, "spectrum.window", "Window", "Hann", "spectrogram")
        add(.display, "spectrum.overlap", "Overlap", -1.0, "spectrogram")
        add(.display, "spectrum.logarithmic", "Frequency scale", true, "spectrogram linear logarithmic")
        add(.display, "spectrum.low", "Low frequency (Hz)", 20.0, "spectrogram")
        add(.display, "spectrum.high", "High frequency (Hz)", 0.0, "spectrogram Nyquist")
        add(.display, "spectrum.floor", "Level floor (dBFS)", -90.0, "spectrogram")
        add(.display, "spectrum.range", "Dynamic range (dB)", 90.0, "spectrogram")
        add(.display, "spectrum.palette", "Palette", "Jade", "spectrogram colour high contrast")
        add(.display, "ruler.secondary", "Second ruler", "off", "timecode sample frames")
        add(.display, "ruler.origin", "Time ruler origin", RulerOrigin.document.rawValue, "source")
        add(.display, "ruler.secondOrigin", "Second ruler origin", RulerOrigin.document.rawValue, "source")
        add(.display, "ruler.rate", "Timecode display rate", "Document", "DF drop frame fps")
        add(.display, "guide.playhead", "Playhead line", GuidePattern.solid.rawValue, "pattern")
        add(.display, "guide.preview", "Preview line", GuidePattern.dashes.rawValue, "pattern")
        add(.display, "guide.grid", "Grid lines", GuidePattern.solid.rawValue, "pattern")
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
        add(.analysis, "detection.find.quiet", "Find silence", false, "audio")
        for tool in DetectionTool.allCases {
            let query = tool.title + " sound silence detection"
            add(.analysis, tool.key("channels"), tool.title + " channel rule", tool.factory.channels.rawValue, query)
            add(.analysis, tool.key("channel"), tool.title + " channel number", 1, query)
            for field in DetectionOptions.numbers {
                // The original pause level and minimum are already catalogued.
                if tool == .pauses && ["minimum", "threshold"].contains(field.name) { continue }
                add(.analysis, tool.key(field.name), tool.title + " · " + tool.label(field),
                    tool.factory[keyPath: field.path], query)
            }
        }
        add(.transport, "transport.stopRule", "Stop", PlaybackRules.Stop.here.rawValue, "return restart")
        add(.transport, "transport.selectionEnd", "At the end of a selection", PlaybackRules.End.finish.rawValue)
        add(.transport, "transport.passPause", "Pause between passes (seconds)", 0.0, "loop playback")
        for tool in AuditionContext.Tool.allCases {
            add(.transport, tool.key("source"), tool.rawValue + " context", AuditionContext.Source.standard.rawValue, "audition preview")
            add(.transport, tool.key("in"), tool.rawValue + " before (seconds)", tool.standard, "lead in audition")
            add(.transport, tool.key("out"), tool.rawValue + " after (seconds)", tool.standard, "lead out audition")
            add(.transport, tool.key("loop"), tool.rawValue + " loop", false, "audition")
            add(.transport, tool.key("pause"), tool.rawValue + " pause (seconds)", 0.0, "audition loop")
        }
        add(.transport, "scrub.mode", "Drag feedback", ScrubGesture.Mode.standard.rawValue, "ruler scrub varispeed")
        add(.transport, "scrub.duration", "Snippet length (seconds)", 0.105, "ruler scrub")
        add(.transport, "scrub.gain", "Scrub gain (dB)", 0.0)
        add(.transport, "scrub.limit", "Maximum scrub speed", 4.0)
        return entries
    }
}
