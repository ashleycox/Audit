import SwiftUI

struct DiscreteEffectControl: View {
    let parameter: EffectParameter
    @Binding var value: Double

    var body: some View {
        // The toggle translates to exactly zero or one in the numeric parameter dictionary
        // used by both presets and renderers.
        if parameter.isToggle {
            Toggle(parameter.label, isOn: Binding(get: { value == 1 }, set: { value = $0 ? 1 : 0 }))
                .accessibilityIdentifier("effectParameter." + parameter.id)
        } else {
            Picker(parameter.label, selection: $value) {
                ForEach(parameter.choices, id: \.0) { item in Text(item.1).tag(item.0) }
            }
            .accessibilityLabel(parameter.label)
            .accessibilityIdentifier("effectParameter." + parameter.id)
        }
    }
}
