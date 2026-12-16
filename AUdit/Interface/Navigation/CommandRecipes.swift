import AppKit

extension CommandDirectory {
    /// Include factory and personal recipes, with the same name resolution as
    /// the effect's own Presets menu. Opening a recipe leaves Apply to the user.
    static func effects(in owner: NSWindow?, defaults: UserDefaults, menus: ApplicationMenus) -> [CommandDestination] {
        var results = [CommandDestination]()
        for command in menus.paletteCommands {
            guard let effect = command.passageEffect else { continue }
            let saved = ProjectEffectLibrary.presets(effect, in: defaults)
            let names = Set(EffectPresetStore.factory(for: effect).keys).union(saved.keys)
            for name in names {
                results.append(.init(id: "effect." + command.rawValue + "." + name, title: name,
                                     location: "Effects → " + effect.title + " → Presets",
                                     hint: "Open " + effect.title + " with this preset.", help: ["apply-and-compare-effects"],
                                     available: { [weak owner] in menus.canRunPaletteCommand(command, in: owner) }) { [weak owner] in
                    menus.openRecipe(command, in: owner, preset: name)
                })
            }
        }
        for name in ProjectEffectLibrary.chains(in: defaults).keys {
            results.append(.init(id: "chain." + name, title: name, location: "Effects → Effect Chain → Presets",
                                 hint: "Open the saved effect chain.", help: ["chain-built-in-effects-and-plug-ins"],
                                 available: { [weak owner] in menus.canRunPaletteCommand(.editEffectChain, in: owner) }) { [weak owner] in
                menus.openRecipe(.editEffectChain, in: owner, preset: name)
            })
        }
        return results
    }

    static func presets(in owner: NSWindow?, defaults: UserDefaults, menus: ApplicationMenus) -> [CommandDestination] {
        let app = ProjectPreferences.owner(of: defaults)?.local ?? defaults
        var items = [CommandDestination]()
        for kind in GeneratorPreset.Kind.all {
            let library = GeneratorPresetLibrary(kind: kind, defaults: defaults)
            guard let snapshot = try? library.snapshot() else { continue }
            let command: EditorCommand
            switch kind {
            case .signal(.tone): command = .generateTone
            case .signal(.noise): command = .generateNoise
            case .signal(.silence): command = .insertSilence
            case .speech: command = .generateTextToSpeech
            }
            for preset in snapshot.saved + snapshot.inherited {
                items.append(.init(id: kind.key + "." + preset.id, title: preset.name,
                                   location: "Tools → Generate → " + command.title + " → Presets",
                                   hint: "Open the generator with this preset.", help: ["save-and-recall-generator-presets"],
                                   available: { [weak owner] in menus.canRunPaletteCommand(command, in: owner) }) { [weak owner] in
                    guard let editor = (owner?.windowController?.document as? SoundDocument)?.session,
                          editor.navigation.dialog == nil, menus.canRunPaletteCommand(command, in: owner) else { return false }
                    editor.navigation.generatorPreset = preset
                    if menus.runPaletteCommand(command, in: owner), editor.navigation.dialog != nil { return true }
                    editor.navigation.generatorPreset = nil
                    return false
                })
            }
        }
        for preset in QuickRecordingPresets(in: app).entries {
            items.append(.init(id: "record." + preset.id.uuidString, title: preset.name, location: "Transport → Quick Recording → Presets",
                               hint: "Select this preset for Quick Recording and open its controls.", help: ["start-a-quick-recording"],
                               available: { !RecordingMenuController.shared.recorder.active }) {
                var library = QuickRecordingPresets(in: app)
                guard !RecordingMenuController.shared.recorder.active, library.entries.contains(preset) else { return false }
                library.select(preset.id, in: app)
                return RecordingMenuController.shared.perform(.showQuickRecording)
            })
        }
        for preset in (try? BatchSplitPreset.decode(defaults.data(forKey: BatchSplitPreset.storageKey))) ?? [] {
            items.append(.init(id: "split." + preset.id.uuidString, title: preset.name, location: "Tools → Batch Split → Presets",
                               hint: "Open Batch Split with these options.", help: ["split-a-batch-of-recordings"],
                               available: { [weak owner] in menus.canRunPaletteCommand(.batchSplitFiles, in: owner) }) { [weak owner] in
                SoundTools.perform(.batchSplit, document: owner?.windowController?.document as? NSDocument, splitPreset: preset)
            })
        }
        for preset in ExpressionPreset.builtIn + ExpressionPreset.saved(in: app) {
            items.append(.init(id: "expression." + preset.id, title: preset.name, location: "Tools → Expression Evaluator → Presets",
                               hint: "Load the formula in Expression Evaluator.", help: ["expression-evaluator"],
                               available: { [weak owner] in menus.canRunPaletteCommand(.expressionEvaluator, in: owner) }) { [weak owner] in
                SoundTools.perform(.expression, document: owner?.windowController?.document as? NSDocument, expression: preset)
            })
        }
        for macro in EditMacro.load(app) {
            items.append(.init(id: "macro." + macro.id.uuidString, title: macro.name, location: "Edit → Macros",
                               hint: "Run this macro on the current document.", help: ["chain-built-in-effects-and-plug-ins"],
                               available: { [weak owner] in menus.paletteMacro(macro, in: owner, run: false) }) { [weak owner] in
                menus.paletteMacro(macro, in: owner, run: true)
            })
        }
        if let data = app.data(forKey: "documentLayouts"),
           let layouts = try? JSONDecoder().decode([String: WaveformWindowLayout].self, from: data) {
            for (name, layout) in layouts {
                items.append(.init(id: "layout." + name, title: name, location: "Appearance → Saved Layouts",
                                   hint: "Apply this layout to the editor.", help: ["arrange-the-waveform-window"],
                                   keywords: "window preset layout", available: { [weak owner] in owner?.windowController?.document != nil }) { [weak owner] in
                    guard let owner, owner.windowController?.document != nil else { return false }
                    layout.apply(to: defaults, window: owner)
                    return true
                })
            }
        }
        return items
    }

    /// Use the host's health records. Discovering a result never instantiates
    /// a vendor editor, and an excluded component cannot be inserted here.
    static func plugins(_ records: [PluginHealth.Record], in owner: NSWindow?, menus: ApplicationMenus) -> [CommandDestination] {
        records.map { record in
            let descriptor = record.descriptor
            let enabled = record.state == .enabled
            let blocked = record.state.rawValue + ". Check the plug-in in Effects settings."
            let path = ["Effects", descriptor.formatName, descriptor.manufacturer].filter { !$0.isEmpty }
            return CommandDestination(id: "plugin." + record.id, title: descriptor.name,
                                      location: path.joined(separator: " → "),
                                      hint: enabled ? "Open the selection plug-in chain with this effect." : blocked,
                                      help: ["chain-built-in-effects-and-plug-ins"], keywords: "plugin plug in audio unit vst",
                                      unavailableReason: { [weak owner] in
                enabled ? menus.unavailableReason(.applySelectionPlugins, in: owner) : blocked
            }, available: { [weak owner] in enabled && menus.canRunPaletteCommand(.applySelectionPlugins, in: owner) }) { [weak owner] in
                guard enabled else { return false }
                return menus.openRecipe(.applySelectionPlugins, in: owner, plugin: descriptor)
            }
        }
    }

    static func topics(_ titles: [String: String]) -> [CommandDestination] {
        titles.map { anchor, title in
            CommandDestination(id: "help." + anchor, title: title, location: "AUdit Help",
                               hint: "Open this topic in Help.", help: [anchor], keywords: "manual how to help guide") {
                HelpDestination.open([anchor], fallback: title)
                return true
            }
        }
    }
}
