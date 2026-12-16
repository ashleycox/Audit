import SwiftUI

struct SignalGeneratorFields: View {
    @Binding var values: SignalGeneratorValues
    var sampleRate: Double?
    var showsDuration = true
    var showsLengthRule = true
    var showsChannelSignals = true

    var body: some View {
        ForEach(values.kind.parameters, id: \.self) { parameter in
            if values.shows(parameter), parameter != .duration || showsDuration,
               parameter != .length || showsLengthRule,
               ![.independentChannels, .toneChannels, .relativePhase].contains(parameter) || showsChannelSignals {
                field(parameter)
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

    @ViewBuilder private func field(_ parameter: SignalGeneratorParameter) -> some View {
        let title = parameter == .frequency && values.shows(.endFrequency) ? "Start frequency (Hz)" : parameter.label(in: values.kind)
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
