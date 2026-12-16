import SwiftUI

/// Keep actions outside the scrolling controls in every processing sheet.
/// The default button and Escape always refer to the same visible actions.
struct ProcessingActions<Leading: View, Primary: View>: View {
    let cancel: () -> Void
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let primary: () -> Primary

    var body: some View {
        HStack {
            leading()
            Spacer(minLength: 8)
            Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
            primary().keyboardShortcut(.defaultAction)
        }
    }
}

struct ParameterReset: View {
    let label: String
    let id: String
    let changed: Bool
    let reset: () -> Void

    var body: some View {
        Button("Reset " + label, systemImage: "arrow.counterclockwise", action: reset)
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .accessibilityLabel("Reset " + label).accessibilityIdentifier("processing.reset." + id)
            .helpTag("Reset " + label).disabled(!changed)
    }
}

/// Only invalid text needs to survive an unmounted editor. Keep the last
/// valid value in the render model and gate Preview, Apply and Save Preset
/// until the user has corrected or reset every unfinished field.
@MainActor @Observable final class ProcessingDrafts {
    struct Field: Hashable {
        let step: UUID?
        let name: String
    }
    private var incomplete: [Field: String] = [:]
    // An unfinished curve edit belongs to the point that was on screen.
    // Switching rack or chain rows must return to the same point.
    private var selections: [Field: Int] = [:]

    func selected(_ step: UUID?, _ name: String) -> Int { selections[.init(step: step, name: name)] ?? 0 }
    func select(_ index: Int, in step: UUID?, _ name: String) { selections[.init(step: step, name: name)] = index }
    func validCurve(_ step: UUID?) -> Bool {
        !incomplete.keys.contains { $0.step == step && ($0.name.hasPrefix("effectCurve.") || $0.name == "spectrumKeyframe.time") }
    }

    var valid: Bool { incomplete.isEmpty }
    subscript(step: UUID?, name: String) -> String? {
        get { incomplete[.init(step: step, name: name)] }
        set { incomplete[.init(step: step, name: name)] = newValue }
    }

    func valid(_ step: UUID?) -> Bool { !incomplete.keys.contains { $0.step == step } }

    func clear(_ step: UUID? = nil, keeping visible: Set<String> = []) {
        incomplete = incomplete.filter { $0.key.step != step || visible.contains($0.key.name) }
        if visible.isEmpty { selections = selections.filter { $0.key.step != step } }
    }

    func clearAll() {
        incomplete.removeAll()
        selections.removeAll()
    }
}

struct ProcessingNumber: View {
    let parameter: EffectParameter
    @Binding var value: Double
    let drafts: ProcessingDrafts
    let step: UUID?
    let identifier: String
    var sliderID: String?
    @State private var spelling: String?
    @FocusState private var editing: Bool

    /// Reject trailing text, incomplete exponents, infinities and fractions
    /// for count controls. The field displays ungrouped digits so comma
    /// locales can also accept a pasted decimal point without ambiguity.
    nonisolated static func parse(_ text: String, locale: Locale = .current) -> Double? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        guard let number = Double(input), number.isFinite else { return nil }
        return number
    }

    static func format(_ number: Double) -> String {
        number.formatted(.number.grouping(.never).precision(.significantDigits(1...10)))
    }

    var body: some View {
        let field = Binding<String>(get: {
            if let pending = drafts[step, parameter.id] { return pending }
            if editing, let spelling, Self.parse(spelling) == value { return spelling }
            return Self.format(value)
        }, set: { text in
            spelling = text
            guard let number = Self.parse(text), parameter.accepts(number) else {
                drafts[step, parameter.id] = text
                return
            }
            drafts[step, parameter.id] = nil
            value = number
        })
        let editor = TextField(parameter.label, text: field)
            .focused($editing)
            .onChange(of: editing) { if !editing { spelling = nil } }
            // All hosts supply a visible label beside the field. Retain
            // the native field name without adding a second spoken copy.
            .labelsHidden().shortcutField(identifier)
            .accessibilityHint(parameter.inputHint)
            .helpTag(parameter.inputHint)
            .frame(width: sliderID == nil ? 92 : 108).multilineTextAlignment(.trailing).monospacedDigit()
        if let sliderID {
            let adjustment = ParameterScale(parameter: parameter, value: $value)
            // The numeric field is also adjustable. Keep both original
            // shortcut IDs, but only one stop and one value in VoiceOver.
            editor
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: adjustment.adjust(1)
                    case .decrement: adjustment.adjust(-1)
                    @unknown default: break
                    }
                }
                .background {
                    ShortcutFocus(name: sliderID, label: parameter.label, focused: $editing, adjust: adjustment.adjust)
                        .accessibilityHidden(true)
                }
        } else { editor }
    }
}

/// One scale for the slider, keyboard and accessibility adjustments.
/// Frequencies spanning a decade use logarithmic travel. Count controls
/// stay integral without drawing one tick for every possible sample.
@MainActor struct ParameterScale {
    let parameter: EffectParameter
    @Binding var value: Double

    private var range: ClosedRange<Double> { parameter.range }
    private var bounded: Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : parameter.initial
    }
    private var logarithmic: Bool {
        parameter.label.hasSuffix("(Hz)") && range.lowerBound > 0 && range.upperBound / range.lowerBound >= 10
    }

    private var position: Binding<Double> {
        let lower = range.lowerBound, upper = range.upperBound
        let span = logarithmic ? log(upper / lower) : upper - lower
        return Binding(get: {
            guard span > 0 else { return 0 }
            return logarithmic ? log(bounded / lower) / span : (bounded - lower) / span
        }, set: { progress in
            let candidate = logarithmic ? lower * exp(progress * span) : lower + progress * span
            let next = progress <= 0 ? lower : progress >= 1 ? upper : candidate
            if next.isFinite { value = parameter.wholeNumber ? next.rounded() : next }
        })
    }

    func adjust(_ direction: Double) {
        if parameter.wholeNumber {
            value = min(range.upperBound, max(range.lowerBound, bounded.rounded() + direction))
        } else {
            position.wrappedValue = position.wrappedValue + direction / 100
        }
    }

    var slider: some View {
        Slider(value: position, in: 0...1)
            .onMoveCommand { direction in
                switch direction {
                case .up, .right: adjust(1)
                case .down, .left: adjust(-1)
                default: break
                }
            }
            .accessibilityHidden(true)
    }
}

extension EffectParameter {
    var wholeNumber: Bool { id == "echoCount" || id == "bandCount" }

    @MainActor var inputHint: String {
        if range.upperBound == .greatestFiniteMagnitude { return "Enter a finite number." }
        // The point editor stores nextUp/nextDown to prevent duplicate
        // coordinates. Describe the actual neighbours and which bounds
        // are open, not rounded machine increments such as 5e-324.
        let point = id == "effectCurve.position"
        let keyframe = id == "spectrumKeyframe.time"
        let above = keyframe || (point && range.lowerBound != EffectEnvelope.spectrum.xRange.lowerBound) || id == "effectCurve.graphMax"
        let below = keyframe || (point && range.upperBound != EffectEnvelope.spectrum.xRange.upperBound) || id == "effectCurve.graphMin"
        let low = ProcessingNumber.format(above ? range.lowerBound.nextDown : range.lowerBound)
        let high = ProcessingNumber.format(below ? range.upperBound.nextUp : range.upperBound)
        if above && below { return "Enter a value greater than \(low) and less than \(high)." }
        if above { return "Enter a value greater than \(low) and no more than \(high)." }
        if below { return "Enter a value of at least \(low) and less than \(high)." }
        let kind = wholeNumber ? "a whole number" : "a value"
        return "Enter \(kind) from \(low) to \(high)."
    }
}

/// Keep the disclosure identifier on the button alone. Assigning it to
/// the enclosing group can replace child field identifiers in SwiftUI.
struct ProcessingOptions<Content: View>: View {
    let changed: Int
    let targets: [ShortcutTarget]
    var invalid = false
    @ViewBuilder let content: () -> Content
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack {
                Image(systemName: open ? "chevron.down" : "chevron.forward")
                    .font(.caption.weight(.semibold)).frame(width: 12).accessibilityHidden(true)
                Text("Additional Options").fontWeight(.medium)
                Spacer(minLength: 8)
                if invalid {
                    Image(systemName: "exclamationmark.triangle").accessibilityLabel("Check the highlighted values")
                } else if changed > 0 {
                    Text("\(changed) changed").foregroundStyle(.secondary).font(.callout)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("processing.options")
        .accessibilityLabel("Additional Options")
        .accessibilityValue((open ? "Expanded" : "Collapsed") + (changed > 0 ? ", \(changed) changed" : ""))
        .onMoveCommand { direction in
            if direction == .right { open = true }
            if direction == .left { open = false }
        }
        .revealShortcuts(targets, whenExpanded: $open)
        .onChange(of: invalid, initial: true) { if invalid { open = true } }
        if open { content() }
    }
}

/// A standalone value has the same field, reset and range check as an
/// effect parameter, even when it has no meaningful slider range.
struct ProcessingValue: View {
    let parameter: EffectParameter
    @Binding var value: Double
    let drafts: ProcessingDrafts
    let identifier: String
    var step: UUID?
    var labelWidth: CGFloat?
    var issue: String?

    var body: some View {
        let unfinished = drafts[step, parameter.id] != nil
        LabeledContent {
            HStack(spacing: 8) {
                ProcessingNumber(parameter: parameter, value: $value, drafts: drafts, step: step, identifier: identifier)
                ParameterReset(label: parameter.label, id: parameter.id, changed: unfinished || value != parameter.initial) {
                    drafts[step, parameter.id] = nil
                    value = parameter.initial
                }
            }
        } label: {
            Text(parameter.label).frame(width: labelWidth, alignment: .leading)
        }
        if let message = unfinished ? parameter.inputHint : issue {
            EffectDependencyWarning(text: message).font(.callout)
        }
    }
}
