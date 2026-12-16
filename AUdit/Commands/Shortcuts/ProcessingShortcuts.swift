import Foundation

/// Register every ordinary control before opening a processor. Dynamic
/// channels, additional EQ bands and third-party parameter trees supplement
/// this catalogue from the active window.
enum ProcessingShortcuts {
    static let targets: Set<ShortcutTarget> = {
        var all = Set<ShortcutTarget>()
        func action(_ scope: String, _ identifier: String, _ label: String? = nil, verb: String = "Activate") {
            all.insert(.init(kind: "control", context: scope, name: identifier, action: verb, label: label))
        }
        func options(_ scope: String) { action(scope, "processing.options", "Advanced") }
        func presets(_ scope: String) {
            for name in ["Presets", "Save Preset", "Remove Preset"] { action(scope, name) }
            action(scope, "Preset name", verb: "Focus")
        }
        func generatorPresets(_ scope: String) {
            presets(scope)
            action(scope, "Presets › Starting Values", verb: "Choose")
        }
        func comparison(_ scope: String) {
            action(scope, "audition.switchAB", "Switch A/B")
            if scope != "Effects Rack" { action(scope, "audition.matchLoudness", "Match preview loudness") }
            for source in ["Original", "Processed"] { action(scope, source) }
            action(scope, "audition.measureAB", "Measure A/B")
        }

        func curve(_ scope: String, _ kind: EffectEnvelope) {
            func field(_ name: String, _ label: String) {
                action(scope, name, label, verb: "Focus")
                action(scope, "processing.reset." + name, "Reset " + label)
            }
            action(scope, "effectCurve.point", "Point")
            action(scope, "effectCurve.add", "Add Point")
            action(scope, "effectCurve.remove", "Remove Point")
            action(scope, "effectCurve.reset", "Reset Invalid Curve")
            field("effectCurve.position", kind.xLabel)
            field("effectCurve.level", kind.yLabel)
            if kind.logarithmic {
                field("effectCurve.graphMin", "Minimum displayed level")
                field("effectCurve.graphMax", "Maximum displayed level")
            }
            if kind == .spectrum {
                action(scope, "spectrumKeyframe.point", "Filter keyframe")
                action(scope, "spectrumKeyframe.add", "Add Keyframe")
                action(scope, "spectrumKeyframe.remove", "Remove Keyframe")
                action(scope, "Reset Invalid Keyframes")
                field("spectrumKeyframe.time", "Keyframe position (%)")
            }
        }

        for effect in EffectDefinition.all {
            let scope = effect.title
            if let envelope = effect.envelope(for: ["profile": 3]) { curve(scope, envelope) }
            let fields = effect.parameters(for: 2)
            for field in fields {
                all.formUnion(ParameterHost.effect(scope).targets(for: field))
                if !effect.changesFormat {
                    all.formUnion(ParameterHost.chain.targets(for: field))
                    all.formUnion(ParameterHost.rack.targets(for: field))
                }
            }
            if fields.contains(where: { effect.additional($0.id) }) { options(scope) }
            if !fields.isEmpty {
                presets(scope)
                action(scope, "processing.resetAll", "Reset")
            }
            if effect.changesFormat { action(scope, "Select All and Continue") }
            if case .basic(.noise) = effect { action(scope, "effect.previewComplementaryNoise", "Play Removed Noise") }
            if case .catalog(let operation) = effect, operation.category == "Restoration" {
                action(scope, "effect.previewComplementaryNoise", "Play Difference")
            }
            if case .catalog(.autoGain) = effect { action(scope, "effectAutoGain.readings", "Preview gain by channel") }
            action(scope, "effect.preview", "Preview or Stop")
            action(scope, "effect.previewOriginal", "Play or Stop Original")
            action(scope, "effect.previewContext", "Preview in context")
            action(scope, "Apply", "Apply to Audio")
            action(scope, "Cancel")
            comparison(scope)
        }
        for operation in BatchEffect.choices {
            for parameter in operation.parameters { all.formUnion(ParameterHost.batch.targets(for: parameter)) }
        }
        for host: ParameterHost in [.batch, .chain, .rack] {
            curve(host.scope, .spectrum)
            options(host.scope)
            action(host.scope, "processing.stepPresets", "Step Presets")
            action(host.scope, "Cancel")
        }
        for name in ["Operation", "Apply"] { action("Batch Step", name) }
        for name in ["Presets", "Add Effect", "Move Up", "Move Down", "Bypass", "Remove"] {
            action("Effect Chain", name)
        }
        for host in ["Effects Rack", "Effect Chain"] {
            action(host, "processing.stepName", "Step preset name", verb: "Focus")
            action(host, "processing.saveStep", "Save step preset")
            action(host, "processing.removeStep", "Remove step preset")
        }
        action("Effect Chain", "Save Preset", "Save Chain")
        action("Effect Chain", "Remove Preset", "Remove Chain")
        action("Effect Chain", "Chain name", verb: "Focus")
        action("Effect Chain", "effectChain.preview", "Preview or Stop")
        action("Effect Chain", "effectChain.previewContext", "Preview in context")
        action("Effect Chain", "Apply Chain", "Apply Chain to Audio")
        action("Effect Chain", "Chain steps", verb: "Focus")
        action("Effect Chain", "effectChain.previewOriginal", "Play Original")
        action("Effect Chain", "processing.resetAll", "Reset Step")
        action("Effects Rack", "processing.resetAll", "Reset Step")
        action("Effects Rack", "rack.preview", "Preview or Stop")
        action("Selection Plug-in Chain", "plugInChain.previewOriginal", "Play Original")
        comparison("Effect Chain")
        comparison("Effects Rack")
        comparison("Selection Plug-in Chain")
        action("Selection Plug-in Chain", "plugInChain.preview", "Preview or Stop")
        action("Selection Plug-in Chain", "plugInChain.previewContext", "Preview in context")
        for scope in ["Selection Plug-in Chain", "Master Effects", "Track Effects"] {
            action(scope, "Plug-ins", verb: "Focus")
            for name in ["Add Effect…", "Remove", "Open Plug-in Editor", "Parameters…", "Move Up", "Move Down", "Cancel"] {
                action(scope, name)
            }
            action(scope, "plugInChain.insertChannel", "Process channels")
            action(scope, "Apply", scope == "Selection Plug-in Chain" ? "Apply to Audio" : "Save Inserts")
        }
        for generator: GeneratorAction in [.insertTone, .replaceTone, .insertNoise, .replaceNoise] {
            let kind: SignalGeneratorKind = generator.isTone ? .tone : .noise
            let scope = generator.title
            generatorPresets(scope)
            for field in kind.parameters where !generator.replacesSelection || (field != .duration && field != .length) {
                all.formUnion(field.targets(for: kind, scope: scope))
            }
            action(scope, "processing.options", "Additional Options")
            action(scope, "processing.preview", "Preview or Stop")
            if generator.replacesSelection { action(scope, "processing.original", "Play or Stop Original") }
            action(scope, "generator.apply", generator.replacesSelection ? "Replace" : "Insert")
            action(scope, "Cancel")
        }
        let silence = "Insert Silence at Playhead"
        generatorPresets(silence)
        action(silence, "Insert")
        action(silence, "Cancel")
        for field in SignalGeneratorKind.silence.parameters {
            all.formUnion(field.targets(for: .silence, scope: silence))
        }
        for scope in ["Generate Text to Speech", "Speech Converter", "Transcribe Audio"] {
            action(scope, "processing.options", "Additional Options")
            generatorPresets(scope)
            action(scope, "Open System Settings")
            action(scope, "generator.speech.voice", "Voice")
            action(scope, "generator.speech.language", "Voice language")
            action(scope, "generator.speech.manageVoices", "Manage System Voices…")
            action(scope, "generator.speech.preview", "Preview or Stop")
            if scope == "Generate Text to Speech" {
                action(scope, "generator.speech.text", "Text to speak", verb: "Focus")
                action(scope, "generator.speech.open", "Open Text File…")
                action(scope, "generator.speech.insert", "Insert")
                action(scope, "generator.speech.cancel", "Cancel or Stop Generating")
            } else {
                action(scope, "speech.text", "Text to speak or transcript", verb: "Focus")
            }
            for (key, label) in [("rate", "Speaking rate"), ("volume", "Volume")] {
                all.formUnion(SpeechGeneratorFields.valueTargets(key, label, in: scope))
                for verb in ["Increase", "Decrease"] { action(scope, "generator.speech." + key, label, verb: verb) }
            }
            all.formUnion(SpeechGeneratorFields.detailTargets(in: scope))
        }
        for name in ["Clipboard placement", "Fade curve", "Apply", "Cancel"] { action("Crossfade", name) }
        action("Crossfade", "Overlap in seconds", verb: "Focus")
        action("Crossfade", "processing.reset.clipboardOverlap", "Reset Overlap in seconds")
        action("Crossfade", "crossfade.preview", "Preview or Stop")
        let spatial = "Spatial Audio Mix"
        action(spatial, "processing.spatial.strength", "Mix strength (%)", verb: "Focus")
        action(spatial, "processing.reset.spatial.strength", "Reset Mix strength (%)")
        for name in ["Choose Recording…", "Audition", "Stop", "Export Output…", "Open Original and Stems as Tracks"] {
            action(spatial, name)
        }
        let evaluator = "Expression Evaluator"
        for item in ["Load Preset", "Insert Source", "Save Preset", "Delete Preset", "Create Sound", "Apply to Selection", "Preview", "Stop Preview"] {
            action(evaluator, item)
        }
        for field in ["Formula", "Constant x", "Constant y", "Frequency f", "Preset name", "Duration (seconds)", "Sample rate (Hz)"] {
            action(evaluator, field, verb: "Focus")
        }
        for (id, label) in [("x", "Constant x"), ("y", "Constant y"), ("f", "Frequency f"), ("channels", "Channels"),
                            ("seconds", "Duration (seconds)"), ("rate", "Sample rate (Hz)")] {
            action(evaluator, "processing.reset.expression." + id, "Reset " + label)
        }
        return all
    }()
}
