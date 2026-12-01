import SwiftUI

struct NavigationDistanceField: View {
    let title: String
    let distance: NavigationDistance
    // Remember the selected unit independently of its value. A unit change can show the
    // value stored for that scale without rewriting other distances.
    @AppStorage private var savedUnit: String?
    @AppStorage private var savedPercent: Double?

    init(_ title: String, _ distance: NavigationDistance) {
        self.title = title
        self.distance = distance
        _savedUnit = AppStorage(distance.unitKey)
        _savedPercent = AppStorage(distance.key(.percent))
    }

    var body: some View {
        let unit = distance.configuredUnit(savedUnit, hasSavedPercent: savedPercent != nil)
        LabeledContent(title) {
            if unit == .interval {
                NudgeIntervalField(preference: distance.key(unit))
            } else {
                NavigationAmount(title: title, distance: distance, unit: unit)
                    .id(unit)
            }
            Picker(title + " units", selection: Binding(get: { unit }, set: { savedUnit = $0.rawValue })) {
                ForEach(distance.units, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier(distance.unitKey)
        }
    }
}

private struct NudgeIntervalField: View {
    let preference: String
    @AppStorage private var interval: NudgeInterval

    init(preference: String) {
        self.preference = preference
        _interval = AppStorage(wrappedValue: NudgeInterval.initial, preference)
    }

    var body: some View {
        Picker("Fine nudge interval", selection: $interval) {
            ForEach(NudgeInterval.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier(preference)
    }
}

private struct NavigationAmount: View {
    let title: String
    let unit: NavigationUnit
    let preference: String
    @AppStorage private var value: Double

    init(title: String, distance: NavigationDistance, unit: NavigationUnit) {
        self.title = title
        self.unit = unit
        preference = distance.key(unit)
        _value = AppStorage(wrappedValue: distance.initial(unit), preference)
    }

    var body: some View {
        TextField(title + " distance", value: $value, format: .number.grouping(.never))
            .labelsHidden().frame(width: 75).multilineTextAlignment(.trailing)
            .accessibilityIdentifier(preference)
            .onSubmit {
                let amount = unit == .frames ? value.rounded() : value
                value = amount.isFinite ? max(unit.limits.lowerBound, min(unit.limits.upperBound, amount)) : unit.limits.lowerBound
            }
    }
}
