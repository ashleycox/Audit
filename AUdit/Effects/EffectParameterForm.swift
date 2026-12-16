import SwiftUI

/// A parameter retains its original identifier in each host, including
/// the numeric field shortcuts in saved batch and rack layouts.
enum ParameterHost: Equatable {
    case effect(String), chain, rack, batch

    var scope: String {
        switch self {
        case .effect(let title): title
        case .chain: "Effect Chain"
        case .rack: "Effects Rack"
        case .batch: "Batch Step"
        }
    }

    func entry(_ id: String) -> String {
        switch self {
        case .effect, .chain: "effectParameter." + id + ".entry"
        case .rack: "rack.parameter." + id
        case .batch: "batch.parameter." + id
        }
    }

    func targets(for parameter: EffectParameter) -> [ShortcutTarget] {
        let id = parameter.id
        let label = parameter.label
        func action(_ name: String, _ verb: String, _ title: String? = nil) -> ShortcutTarget {
            .init(kind: "control", context: scope, name: name, action: verb, label: title ?? label)
        }
        var result = [action("processing.reset." + id, "Activate", "Reset " + label)]
        if parameter.hasFixedChoices { result.append(action("effectParameter." + id, "Activate")) }
        else {
            result.append(action(entry(id), "Focus"))
            if self != .batch {
                for verb in ["Increase", "Decrease", "Focus"] { result.append(action("effectParameter." + id + ".slider", verb)) }
            }
        }
        return result
    }
}

extension EffectDefinition {
    /// Keep the controls for an operating mode together. In particular a
    /// choice must not reveal a dependent field behind a closed disclosure.
    func additional(_ id: String) -> Bool {
        if ["fftSize", "overlap", "independent", "perBandTiming", "noiseLinkEnabled",
            "spectralPitch", "windowMS", "searchMS", "similarityOverlap", "synthPhase", "stn"].contains(id) { return true }
        switch self {
        case .basic(.gate): return ["hold", "ignoreMS", "hysteresis"].contains(id)
        case .basic(.compressor), .catalog(.compression):
            return ["detector", "knee", "dynamicsMix", "anticipate", "smooth"].contains(id)
        case .basic(.echo): return ["pingPong", "echoSeries", "echoCount"].contains(id)
        case .basic(.reverb): return ["delayScale", "preDelay", "damping", "stereoWidth"].contains(id)
        case .basic(.lowpass), .basic(.highpass): return ["referenceFilter", "sweep", "toCutoff"].contains(id)
        case .basic(.noise): return ["noiseLimiter", "noiseMaximum", "noiseRecovery"].contains(id)
        case .catalog(.bandpass), .catalog(.bandstop): return ["sections", "sweep", "endFromHz", "endToHz"].contains(id)
        case .catalog(.flanger): return ["baseDelay", "waveShape", "stereoSweep", "tremolo", "tremoloRate", "tremoloShape", "separateMix", "dryMix"].contains(id)
        case .catalog(.autoGain): return ["interval", "silence"].contains(id)
        case .catalog(.multiband): return id.hasSuffix("Knee") || id.hasSuffix("Attack") || id.hasSuffix("Release") || id == "dynamicsMix"
        case .catalog(.adaptiveDenoise), .catalog(.humRemoval), .catalog(.reduceReverb), .catalog(.mouthClicks), .catalog(.restoreGaps):
            return id == "restorationMix"
        default: return false
        }
    }
}

struct EffectParameterForm: View {
    let host: ParameterHost
    let effect: EffectDefinition?
    let parameters: [EffectParameter]
    @Binding var values: [String: Double]
    let drafts: ProcessingDrafts
    var step: UUID?
    var rate: Double?
    @State private var advanced = false

    private var editorFields: Set<String> {
        var visible = Set(parameters.map(\.id))
        if let kind = effect?.envelope(for: values) {
            visible.formUnion(["effectCurve.position", "effectCurve.level"])
            if kind.logarithmic { visible.formUnion(["effectCurve.graphMin", "effectCurve.graphMax"]) }
            if kind == .spectrum && values["dynamicSpectrum"] == 1 { visible.insert("spectrumKeyframe.time") }
        }
        return visible
    }

    var body: some View {
        let extra = parameters.filter { effect?.additional($0.id) == true }
        let main = parameters.filter { effect?.additional($0.id) != true }
        rows(main)
            .onChange(of: editorFields) { _, ids in
                // A mode switch may remove the field being edited. An
                // invisible draft must not keep the step disabled.
                if !drafts.valid(step) { drafts.clear(step, keeping: ids) }
            }
        if !extra.isEmpty {
            let invalid = extra.contains { self.invalid($0) != nil }
            let count = extra.filter(changed).count
            DisclosureGroup(isExpanded: $advanced) {
                rows(extra).padding(.top, 5)
            } label: {
                Text(count == 0 ? "Advanced" : "Advanced · \(count) changed")
                    .accessibilityIdentifier("processing.options")
            }
            .revealShortcuts(extra.flatMap(host.targets), whenExpanded: $advanced)
            .onChange(of: invalid, initial: true) { if invalid { advanced = true } }
        }
    }

    private func changed(_ p: EffectParameter) -> Bool {
        drafts[step, p.id] != nil || (values[p.id] ?? p.initial) != p.initial
    }

    /// Cross-field errors belong next to the affected control rather than
    /// in a modal alert. Use the renderer's format check for rate limits.
    private func invalid(_ p: EffectParameter) -> String? {
        if drafts[step, p.id] != nil || !p.accepts(values[p.id] ?? p.initial) { return p.inputHint }
        guard let effect else { return nil }
        switch effect {
        case .catalog(.multiband):
            if p.id == "high", (values["low"] ?? 250) >= (values["high"] ?? 3000) { return "Enter a frequency above the lower crossover." }
            if p.id == "upperSplit", (values["high"] ?? 3000) >= (values["upperSplit"] ?? 8000) { return "Enter a frequency above the middle crossover." }
        case .catalog(.stereoCenter), .catalog(.frequencyBlend):
            if p.id == "to", (values["from"] ?? 0) >= (values["to"] ?? 16_000) { return "Enter a frequency above From." }
        case .basic(.reduceVocals):
            if p.id == "bandTo", (values["bandFrom"] ?? 200) >= (values["bandTo"] ?? 12_500) { return "Enter a frequency above Bandstop from." }
        case .catalog(.bandpass), .catalog(.bandstop):
            guard let rate else { break }
            if p.id == "frequency", (values[p.id] ?? p.initial) >= rate / 2 { return "Enter a frequency below \(ProcessingNumber.format(rate / 2)) Hz." }
            if p.id == "toHz" || p.id == "endToHz" {
                let low = p.id == "toHz" ? values["fromHz"] ?? 200 : values["endFromHz"] ?? 400
                let high = values[p.id] ?? p.initial
                if low >= high { return "Enter a frequency above the lower frequency." }
                if high >= rate / 2 { return "Enter a frequency below \(ProcessingNumber.format(rate / 2)) Hz." }
            }
        case .catalog(.parametric):
            guard let rate, let suffix = p.id.split(separator: ".").last, ["frequency", "width"].contains(suffix) else { break }
            let prefix = String(p.id.dropLast(suffix.count))
            let shape = ParametricFilterShape(setting: values[prefix + "filterShape"])
            if values[prefix + "enabled"] != 0, !shape.usesGain || (values[prefix + "gain"] ?? 0) != 0,
               (values[p.id] ?? p.initial) >= rate / 2 { return "Enter a value below \(ProcessingNumber.format(rate / 2)) Hz." }
        default: break
        }
        return nil
    }

    private func rows(_ items: [EffectParameter]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(items) { p in
                let binding = Binding(get: { values[p.id] ?? p.initial }, set: { next in
                    drafts[step, p.id] = nil
                    if let effect { effect.assignParameter(p, value: next, to: &values) }
                    else { values[p.id] = next }
                })
                HStack(spacing: 8) {
                    if p.hasFixedChoices {
                        DiscreteEffectControl(parameter: p, value: binding)
                        Spacer(minLength: 0)
                    } else {
                        let slider = host != .batch && p.range.upperBound > p.range.lowerBound
                        Text(p.label).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: labelWidth, alignment: .leading).accessibilityHidden(true)
                        if slider { ParameterScale(parameter: p, value: binding).slider.frame(minWidth: 48) }
                        else { Spacer(minLength: 0) }
                        let field = ProcessingNumber(parameter: p, value: binding, drafts: drafts, step: step,
                            identifier: host.entry(p.id), sliderID: slider ? "effectParameter." + p.id + ".slider" : nil)
                        if usesFooterReset {
                            // The footer resets the only value. Retain an
                            // assigned per-parameter key on the field.
                            field.shortcutAction(.init(kind: "control", context: host.scope,
                                                      name: "processing.reset." + p.id, action: "Activate",
                                                      label: "Reset " + p.label), enabled: changed(p)) {
                                binding.wrappedValue = p.initial
                            }
                        } else { field }
                    }
                    if !usesFooterReset {
                        ParameterReset(label: p.label, id: p.id, changed: changed(p)) { binding.wrappedValue = p.initial }
                    }
                }
                if let message = invalid(p) {
                    EffectDependencyWarning(text: message).font(.callout)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var usesFooterReset: Bool {
        if case .basic(.gain) = effect { return host != .batch }
        return false
    }

    private var labelWidth: CGFloat {
        switch host {
        case .effect: parameters.count == 1 ? 100 : 176
        case .rack, .chain: 146
        case .batch: .infinity
        }
    }
}

/// A step stores a copy of the numbers. Choosing a preset never changes
/// the channel selection, clip ranges, bypass status or other steps.
struct StepPresets: View {
    let effect: EffectDefinition
    let defaults: UserDefaults
    let channels: Int
    var values: [String: Double]?
    var valid = true
    let replace: ([String: Double]) -> Void
    @State private var name = ""
    @State private var saved: ProjectEffectLibrary.Presets?

    private func writable(_ key: String) -> Bool {
        ProjectEffectLibrary.writable(effect, in: defaults)[key] != nil
    }

    var body: some View {
        let factory = EffectPresetStore.factory(for: effect)
        let user = saved ?? ProjectEffectLibrary.presets(effect, in: defaults)
        Menu("Step Presets") {
            Button("Reset Parameters") {
                name = ""
                replace(effect.defaults(channels: channels))
            }
            ForEach(Set(factory.keys).union(user.keys).sorted(), id: \.self) { name in
                if let values = user[name] ?? factory[name] {
                    Button(name) {
                        self.name = name
                        replace(effect.defaults(channels: channels).merging(values) { _, preset in preset })
                    }.disabled(!effect.accepts(values, channels: channels))
                }
            }
        }.accessibilityIdentifier("processing.stepPresets").fixedSize()
        if let values {
            EffectPresetControls(kind: .step, name: $name,
                                 valid: valid && effect.accepts(values, channels: channels),
                                 existing: writable, writable: writable) { key in
                ProjectEffectLibrary.savePreset(values, named: key, for: effect, in: defaults)
                saved = ProjectEffectLibrary.presets(effect, in: defaults)
            } remove: { key in
                ProjectEffectLibrary.savePreset(nil, named: key, for: effect, in: defaults)
                saved = ProjectEffectLibrary.presets(effect, in: defaults)
            }
        }
    }
}
