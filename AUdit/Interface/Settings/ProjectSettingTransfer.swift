import Foundation

/// Transfer a versioned selection of settings. A document preference payload
/// alone is deliberately not a settings file. It lacks the selected sections
/// needed to distinguish an omitted section from a deliberate empty one.
@MainActor enum ProjectSettingTransfer {
    struct Review {
        let sections: Set<SettingsPane>
        let changes: [String]
        let exported: [String]
        let conflicts: Int
        let missing: [String]
        let result: [String: Any]
    }

    private static let version = 1
    private static let excluded: Set<String> = [
        "recordingInput", "dictationInput", "recordingOffsets", "playbackDevice", "monitorDevice",
        "playbackPair", "monitorPair", "outputBufferFrames", "warnAboutLayeredAudioSave",
        QuickRecordingPresets.libraryKey, "projectTemplates", "documentLayouts", "builtInChains",
        WorkPrivacy.commands, WorkPrivacy.analysis, "keepRecordingHistory",
        "commandPalettePinned", ProjectListeningPreview.preferenceKey, "generator.speech.presets"
    ]

    /// Folder access, hardware identities and library content must not enter
    /// a transfer indirectly through a selected section or a hand-edited file.
    @MainActor private struct Index {
        let entries: [SettingEntry]
        let schema: ProjectPreferenceSchema
        var byID: [String: SettingEntry] = [:]
        var sections: [String: SettingsPane] = [:]

        init(_ defaults: UserDefaults) {
            entries = SettingEntry.catalogue(in: defaults)
            schema = ProjectPreferenceSchema(entries)
            for entry in entries where entry.encoder == nil {
                byID[entry.key] = entry
                sections[entry.key] = entry.pane
            }
            for format in AudioEncoding.allCases { sections[ProjectEncoderOverrides.key(format)] = .files }
            for effect in EffectDefinition.all {
                sections["effect.presets." + effect.title] = .effects
                sections["effect.last." + effect.title] = .effects
            }
            for key in ["showSelectionControls", "showEditorTransport"] { sections[key] = .display }
        }

        func section(_ key: String) -> SettingsPane? {
            guard !excluded.contains(key), !ProjectPreferenceSchema.shared.contains(key),
                  !ProjectPreferenceSchema.folders.contains(key), !key.hasPrefix("warning."),
                  !key.hasPrefix("recordingCalibration."), !key.hasPrefix("shortcut") else { return nil }
            if key.hasPrefix("plugin.editor.") { return ProjectPreferenceSchema.isPlugin(key) ? .effects : nil }
            return sections[key]
        }

        /// Earlier transfers stored the waveform Record button in Playback.
        /// Accept its former section only when that key was explicitly in
        /// the file. Replacing Playback alone today leaves Recording intact.
        func section(_ key: String, from source: (sections: Set<SettingsPane>, values: [String: Any])) -> SettingsPane? {
            if key == "recordButtonDictation", source.values[key] != nil,
               !source.sections.contains(.recording), source.sections.contains(.transport) {
                return .transport
            }
            return section(key)
        }

        func accepts(_ key: String, value: Any) -> Bool {
            guard section(key) != nil, schema.accepts(key, value: value) else { return false }
            // Opaque data can carry a device, a bookmark or an entire library.
            // Transfer only blobs with a checked decoder.
            if value is Data {
                if key == ExportSetup.key || key == SavedAnalysisRecipe.key { return true }
                return AudioEncoding.allCases.contains { key == ProjectEncoderOverrides.key($0) || key == DeliverySpecification.key($0) }
            }
            return true
        }
    }

    static func capture(_ preferences: ProjectPreferences, panes: Set<SettingsPane>, includeInherited: Bool = false) throws -> Data {
        try captureValues(preferences.defaults, explicit: preferences.explicitValues, panes: panes, inherited: includeInherited)
    }

    static func capture(defaults: UserDefaults, panes: Set<SettingsPane>) throws -> Data {
        try captureValues(defaults, explicit: [:], panes: panes, inherited: true)
    }

    private static func captureValues(_ defaults: UserDefaults, explicit: [String: Any],
                                      panes: Set<SettingsPane>, inherited: Bool) throws -> Data {
        let index = Index(defaults)
        let selected = panes.subtracting([.shortcuts])
        var values = explicit
        if inherited {
            for (key, section) in index.sections where selected.contains(section) {
                if let value = defaults.object(forKey: key) ?? index.byID[key]?.factory { values[key] = value }
            }
            if selected.contains(.files) {
                for format in AudioEncoding.allCases {
                    var overrides = ProjectEncoderOverrides(format: format)
                    overrides.record(.defaults(for: format, in: defaults), against: nil)
                    overrides.write(to: &values)
                }
            }
        }
        values = values.filter { pair in
            guard let section = index.section(pair.key), selected.contains(section) else { return false }
            return index.accepts(pair.key, value: pair.value)
        }
        try captureRecipe(in: &values, from: defaults)
        // Transfer only presets actually referenced by a starting choice.
        for effect in EffectDefinition.all {
            let key = "effect.presets." + effect.title
            values.removeValue(forKey: key)
            guard let choice = values["effect.start." + effect.title] as? String, choice.hasPrefix("preset.") else { continue }
            let name = String(choice.dropFirst("preset.".count))
            // An unavailable dependency must not be replaced by a local
            // preset of the same name during export or template capture.
            if let issue = ProjectEffectLibrary.issue(effect, in: defaults) { throw TimelineFailure.invalid(issue) }
            if let parameters = ProjectEffectLibrary.parameters(effect, in: defaults) {
                values[key] = [name: parameters]
            }
        }
        let object: [String: Any] = ["version": version, "sections": selected.map(\.rawValue).sorted(), "values": values]
        return try encoded(object)
    }

    static func sections(in data: Data) throws -> Set<SettingsPane> {
        try decode(data, index: Index(.standard)).sections
    }

    private static func encoded(_ object: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0)
    }

    private static func decode(_ data: Data, index: Index) throws -> (sections: Set<SettingsPane>, values: [String: Any]) {
        guard data.count <= 16 * 1024 * 1024,
              let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = root["version"] as? NSNumber, CFGetTypeID(version) != CFBooleanGetTypeID(),
              version == NSNumber(value: Self.version),
              let names = root["sections"] as? [String], var values = root["values"] as? [String: Any] else {
            throw TimelineFailure.invalid("Choose an AUdit settings file in a supported version.")
        }
        let sections = Set(names.compactMap(SettingsPane.init(rawValue:)))
        guard sections.count == names.count, !sections.contains(.shortcuts) else {
            throw TimelineFailure.invalid("This file contains an unsupported settings section.")
        }
        for (key, value) in values {
            guard let section = index.section(key, from: (sections, values)), sections.contains(section), index.accepts(key, value: value) else {
                throw TimelineFailure.invalid("Cannot import the setting “\(key)”. No settings were changed.")
            }
        }
        try checkedRecipe(in: &values)
        return (sections, values)
    }

    static func projectPayload(_ data: Data, panes: Set<SettingsPane>) throws -> Data? {
        let index = Index(.standard)
        let decoded = try decode(data, index: index)
        let chosen = decoded.values.filter { pair in index.section(pair.key, from: decoded).map(panes.contains) == true }
        if let issue = missingDependencies(chosen).first { throw TimelineFailure.invalid(issue) }
        return chosen.isEmpty ? nil : try encoded(chosen)
    }

    private static func missingDependencies(_ values: [String: Any]) -> [String] {
        var missing = EffectDefinition.all.compactMap { effect -> String? in
            guard let choice = values["effect.start." + effect.title] as? String, choice.hasPrefix("preset.") else { return nil }
            let name = String(choice.dropFirst("preset.".count))
            let presets = values["effect.presets." + effect.title] as? [String: [String: Double]]
            return presets?[name] == nil && EffectPresetStore.factory(for: effect)[name] == nil ? "Missing \(effect.title) preset “\(name)”." : nil
        }
        if let name = values[SavedAnalysisRecipe.selectedKey] as? String, !name.isEmpty,
           values[SavedAnalysisRecipe.key] == nil {
            missing.append("Missing analysis recipe “\(name)”.")
        }
        return missing
    }

    /// Validate the whole transfer before computing a new domain. Replacing
    /// only clears portable keys in sections the source explicitly supplied.
    static func review(_ data: Data, for preferences: ProjectPreferences, panes: Set<SettingsPane>, replacing: Bool,
                       exporting: Bool = false) throws -> Review {
        let index = Index(preferences.defaults)
        let decoded = try decode(data, index: index)
        let chosen = panes.intersection(decoded.sections)
        func includes(_ key: String) -> Bool { index.section(key, from: decoded).map(chosen.contains) == true }
        var incoming = decoded.values.filter { includes($0.key) }
        let original = preferences.explicitValues
        // A merge can update a starting choice. It must never overwrite
        // another preset saved under the same name in the receiving project.
        for effect in EffectDefinition.all {
            let key = "effect.presets." + effect.title, choice = "effect.start." + effect.title
            guard let presets = incoming[key] as? ProjectEffectLibrary.Presets,
                  let existing = original[key] as? ProjectEffectLibrary.Presets else { continue }
            var imported = ProjectEffectLibrary.Presets()
            var reserved = existing
            let start = incoming[choice] as? String
            for name in presets.keys.sorted() {
                guard let parameters = presets[name] else { continue }
                let label = ProjectEffectLibrary.retain(parameters, named: name, in: &reserved)
                imported[label] = parameters
                if start == "preset." + name { incoming[choice] = "preset." + label }
            }
            incoming[key] = imported
        }
        if !exporting { try mergeRecipe(in: &incoming, into: preferences.defaults) }
        var next = original
        if replacing {
            for (key, value) in original where includes(key) && index.accepts(key, value: value)
                && !key.hasPrefix("effect.presets.") && key != SavedAnalysisRecipe.key {
                next[key] = nil
            }
        }
        for (key, value) in incoming {
            if key == ExportSetup.key, let data = value as? Data {
                // Decode and encode again to discard unknown JSON fields.
                // Merge by the same stable, case-insensitive name as the UI.
                let imported = try ExportSetup.decode(data)
                let ids = Set(imported.map(\.id))
                let current = replacing || exporting ? [] : try ExportSetup.decode(preferences.defaults.data(forKey: key) ?? Data())
                next[key] = try ExportSetup.encoded(current.filter { !ids.contains($0.id) } + imported)
            } else if key.hasPrefix("effect.presets."), let presets = value as? [String: [String: Double]] {
                var combined = original[key] as? [String: [String: Double]] ?? [:]
                combined.merge(presets) { _, new in new }
                next[key] = combined
            } else if !replacing, let format = AudioEncoding.allCases.first(where: { ProjectEncoderOverrides.key($0) == key }),
                      let patch = ProjectEncoderOverrides.decode(value as? Data, format: format) {
                var combined = ProjectEncoderOverrides.read(format, in: preferences.defaults) ?? .init(format: format)
                let settings = patch.applying(to: .init(encoding: format))
                for option in EncoderOption.supported(by: format) where patch.fields.contains(option.id) {
                    combined.pin(option, from: settings)
                }
                combined.write(to: &next)
            } else { next[key] = value }
        }
        var conflicts = 0
        var changes: [String] = []
        var exported: [String] = []
        for key in Set(original.keys).union(next.keys).sorted() {
            if let old = original[key] as? NSObject, old.isEqual(next[key]) { continue }
            if original[key] != nil, next[key] != nil { conflicts += 1 }
            if let format = AudioEncoding.allCases.first(where: { ProjectEncoderOverrides.key($0) == key }) {
                let old = ProjectEncoderOverrides.decode(original[key] as? Data, format: format)
                let new = ProjectEncoderOverrides.decode(next[key] as? Data, format: format)
                let base = EncoderSettings.defaults(for: format, in: preferences.local)
                let a = old?.applying(to: base) ?? base
                let b = new?.applying(to: base) ?? base
                for option in EncoderOption.supported(by: format) where option.differs(a, b) || (old?.fields.contains(option.id) == true) != (new?.fields.contains(option.id) == true) {
                    let label = format.displayName + " · " + option.label
                    exported.append(label + " · " + option.value(b))
                    changes.append(label + " · " + option.value(a) + " → " + option.value(b))
                }
            } else {
                let entry = index.byID[key]
                func display(_ value: Any?) -> String {
                    guard let value else { return "Use AUdit Setting" }
                    if AudioEncoding.allCases.contains(where: { DeliverySpecification.key($0) == key }),
                       let limits = DeliverySpecification.decode(value as? Data) { return limits.summary }
                    if key == SavedAnalysisRecipe.selectedKey, value as? String == "" { return "Current settings" }
                    if key == SavedAnalysisRecipe.key {
                        return SavedAnalysisRecipe.decode(value as? Data).map(\.name).joined(separator: ", ")
                    }
                    if let presets = value as? [String: [String: Double]] { return presets.keys.sorted().joined(separator: ", ") }
                    return entry?.display(value) ?? String(describing: value)
                }
                let label = entry?.label ?? key
                exported.append(label + " · " + display(next[key]))
                changes.append(label + " · " + display(original[key]) + " → " + display(next[key]))
            }
        }
        return Review(sections: chosen, changes: changes, exported: exported, conflicts: conflicts, missing: missingDependencies(incoming), result: next)
    }

    static func apply(_ data: Data, to preferences: ProjectPreferences, panes: Set<SettingsPane>, replacing: Bool) throws {
        let review = try review(data, for: preferences, panes: panes, replacing: replacing)
        if let issue = review.missing.first { throw TimelineFailure.invalid(issue) }
        if !review.changes.isEmpty { preferences.replaceValues(review.result) }
    }
}
