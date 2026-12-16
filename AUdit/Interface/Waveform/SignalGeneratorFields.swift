import SwiftUI

struct SignalGeneratorFields: View {
    @Binding var values: SignalGeneratorValues
    var sampleRate: Double?
    var showsDuration = true
    var showsLengthRule = true
    var showsChannelSignals = true

    var scope = "Insert Silence at Playhead"

    private var extra: [SignalGeneratorParameter] {
        values.kind.parameters.filter {
            [.phase, .toneChannels, .relativePhase, .distribution, .lowCut, .highCut, .seed, .independentChannels].contains($0)
        }
    }

    var body: some View {
        let primary = values.kind.parameters.filter { !extra.contains($0) }
        if sampleRate == nil {
            Section("Starting values") { rows(primary) }
            if !extra.isEmpty { SettingsSection(values.kind == .noise ? .noiseDetails : .toneDetails) { rows(extra) } }
        } else {
            rows(primary)
            if !extra.isEmpty {
                ProcessingOptions(changed: extra.filter { values[$0] != values.initial($0, rate: sampleRate) }.count,
                                  targets: extra.filter(visible).flatMap { $0.targets(for: values.kind, scope: scope) },
                                  invalid: issue.map { extra.contains($0.field) } == true) {
                    rows(extra)
                }
            }
        }
    }

    private var issue: SignalIssue? { values.issue(sampleRate: sampleRate, checkDuration: showsDuration) }

    private func visible(_ parameter: SignalGeneratorParameter) -> Bool {
        values.shows(parameter) && (parameter != .duration || showsDuration) &&
            (parameter != .length || showsLengthRule) &&
            (![.independentChannels, .toneChannels, .relativePhase].contains(parameter) || showsChannelSignals)
    }

    private func rows(_ parameters: [SignalGeneratorParameter]) -> some View {
        ForEach(parameters, id: \.self) { parameter in
            if visible(parameter) {
                if let sampleRate {
                    let initial = values.initial(parameter, rate: sampleRate)
                    LabeledContent(title(parameter)) {
                        HStack(spacing: 8) {
                            field(parameter).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                            ParameterReset(label: title(parameter), id: "generator." + parameter.rawValue,
                                           changed: values[parameter] != initial) { values[parameter] = initial }
                        }
                    }
                } else {
                    let key = parameter.key(in: values.kind)
                    field(parameter).projectSetting(key).id(key)
                }
                if let issue, issue.field == parameter {
                    EffectDependencyWarning(text: issue.message + (sampleRate == nil ? " These changes have not been saved." : ""))
                        .font(.callout)
                }
                if parameter == .relativePhase {
                    hint("Each selected channel starts this many degrees after the previous one.")
                }
                if parameter == .harmonics {
                    hint("Enter weights in harmonic order, separated by spaces. Add @degrees for phase, as in 0.5@90.")
                }
                if parameter == .spectrum {
                    hint("Separate frequency@gain pairs with spaces, as in 100@−12 for 100 Hz at −12 dB.")
                }
            }
        }
    }

    private func title(_ parameter: SignalGeneratorParameter) -> String {
        parameter == .frequency && values.shows(.endFrequency) ? "Start frequency (Hz)" : parameter.label(in: values.kind)
    }

    @ViewBuilder private func field(_ parameter: SignalGeneratorParameter) -> some View {
        let title = title(parameter)
        // Settings search identifies default values by generator kind. The live generator
        // sheet identifies the active parameter independently of the currently selected
        // kind.
        let id = sampleRate == nil ? parameter.key(in: values.kind) : "generator." + parameter.rawValue
        if let choices = parameter.choices {
            Picker(title, selection: $values[parameter]) {
                ForEach(choices, id: \.self) { Text($0).tag($0) }
            }.accessibilityLabel(title).accessibilityIdentifier(id)
        } else {
            let prompt: String? = switch parameter {
            case .highCut: sampleRate.map { ($0 / 2).formatted() } ?? "Half the sample rate"
            case .seed: "Random each time"
            default: nil
            }
            TextField(title, text: $values[parameter], prompt: prompt.map { Text($0) })
                .accessibilityLabel(title).accessibilityIdentifier(id)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: sampleRate == nil ? .infinity : 200, alignment: .leading)
    }
}

extension SignalGeneratorParameter {
    func targets(for kind: SignalGeneratorKind, scope: String) -> [ShortcutTarget] {
        let id = "generator." + rawValue
        let title = label(in: kind)
        return [
            .init(kind: "control", context: scope, name: id, action: choices == nil ? "Focus" : "Activate", label: title),
            .init(kind: "control", context: scope, name: "processing.reset." + id, action: "Activate", label: "Reset " + title)
        ]
    }
}
