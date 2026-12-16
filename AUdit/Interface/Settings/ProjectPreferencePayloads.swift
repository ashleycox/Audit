import Foundation

extension ProjectPreferenceSchema.Rule {
    /// Validate with the renderer's own parameter ranges, discrete choices
    /// and cross-field constraints. Channel-dependent effects (pan, centre,
    /// stereo matching) can be saved before any project audio is loaded.
    static func validParameters(_ raw: Any, for effect: EffectDefinition) -> Bool {
        guard let parameters = raw as? [String: NSNumber],
              parameters.allSatisfy({ name($0.key) && CFGetTypeID($0.value) != CFBooleanGetTypeID() && $0.value.doubleValue.isFinite }) else {
            return false
        }
        return effect.accepts(parameters.mapValues(\.doubleValue), channels: 2)
    }

    static func json<T: Decodable>(_ type: T.Type, _ check: @escaping (T) -> Bool) -> Self {
        .data { data in
            guard let value = try? JSONDecoder().decode(type, from: data) else { return false }
            return check(value)
        }
    }

    static func validRules(_ rules: [SpeechPunctuationRule]) -> Bool {
        Set(rules.map(\.id)).count == rules.count && rules.allSatisfy { $0.validationError == nil }
    }
}

extension ProjectPreferenceSchema {
    static var payloadRules: [String: Rule] {
        var rules: [String: Rule] = [:]
        for key in folders {
            // These bytes are read only from a locally acquired capability.
            // A project contains a UUID (or no value) instead.
            rules[key] = .data { _ in true }
        }
        for key in ["recordingInput", "dictationInput"] {
            rules[key] = .json(RecordingRoute.self) { $0.validConfiguration }
        }
        // Only a project track can keep more than two input channels.
        rules["projectRecordingInput"] = .json(RecordingRoute.self) { $0.validProjectConfiguration }
        rules[QuickRecordingPresets.libraryKey] = .data(QuickRecordingPresets.valid)
        rules[EquipmentRole.libraryKey] = .json([EquipmentRole].self) { roles in
            Set(roles.map(\.id)).count == roles.count && roles.allSatisfy {
                Rule.name($0.name) && ($0.channels == 2 || ($0.kind == .input && $0.channels == 1))
            }
        }
        rules["generator.speech.list"] = .json(SpeechGeneratorOptions.PunctuationList.self) { Rule.validRules($0.rules) }
        rules[SpeechPunctuationPreset.storageKey] = .json([SpeechPunctuationPreset].self) { presets in
            Set(presets.map(\.id)).count == presets.count && presets.allSatisfy { Rule.name($0.name) && Rule.validRules($0.rules) }
        }
        rules[WaveformWindowLayout.toolbar] = .json([String].self) { $0.allSatisfy(Rule.name) }
        rules["documentLayouts"] = .json([String: WaveformWindowLayout].self) { library in
            library.allSatisfy { name, layout in
                guard Rule.name(name), layout.toolbarItems?.allSatisfy(Rule.name) != false else { return false }
                if let size = layout.size, !size.width.isFinite || !size.height.isFinite || size.width <= 0 || size.height <= 0 {
                    return false
                }
                return true
            }
        }
        rules["projectTemplates"] = .json([ProjectTemplate].self) { templates in
            Set(templates.map(\.name)).count == templates.count && templates.allSatisfy { template in
                guard Rule.name(template.name), (try? template.project.validate()) != nil else { return false }
                guard let data = template.settings else { return true }
                // A nested template cannot smuggle a folder capability or
                // recursively embed further template libraries.
                guard let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
                return values.keys.allSatisfy { !folders.contains($0) && !shared.contains($0) && $0 != "projectTemplates" }
            }
        }
        rules["builtInChains"] = .json([String: [BuiltInStep]].self) { chains in
            chains.allSatisfy { name, steps in
                Rule.name(name) && ProjectEffectLibrary.validChain(steps)
            }
        }
        rules[SavedAnalysisRecipe.key] = .data { data in
            guard let saved = try? JSONDecoder().decode([SavedAnalysisRecipe].self, from: data) else { return false }
            return saved == SavedAnalysisRecipe.decode(data)
        }
        rules[ExportSetup.key] = .data { (try? ExportSetup.decode($0)) != nil }
        return rules
    }
}
