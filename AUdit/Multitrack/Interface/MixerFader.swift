import SwiftUI

/// The field and the fader are two ways to change a single parameter.
/// Leave the numeric editor as the sole accessibility stop, with the same
/// incremental actions as the slider. A drag creates just one undo step.
struct MixerFader<Meters: View>: View {
    enum Kind { case gain, pan }
    let kind: Kind
    let id: String
    let channel: String
    let value: Double
    var editable = true
    @Binding var inUse: Bool
    let set: (Double, Double) -> Void
    @ViewBuilder var meters: () -> Meters
    @FocusState private var editing: Bool
    @State private var original: Double?
    @State private var drag: Double?
    private var limits: ClosedRange<Double> { kind == .pan ? -100...100 : -96...24 }
    private var label: String { kind == .pan ? "Pan (%)" : "Gain (dB)" }

    var body: some View {
        let position = Binding(get: { drag ?? value }, set: { next in
            guard editable, next.isFinite else { return }
            let bounded = min(limits.upperBound, max(limits.lowerBound, next))
            if original == nil { set(bounded, value) }
            else { drag = bounded }
        })
        VStack(spacing: 3) {
            if kind == .gain {
                HStack(spacing: 8) {
                    VerticalGain(value: position, limits: limits, adjust: adjust, editing: gesture)
                        .frame(width: 25).disabled(!editable).accessibilityHidden(true)
                    meters()
                }
            }
            HStack(spacing: 4) {
                Text(label).accessibilityHidden(true)
                Spacer(minLength: 0)
                TextField(label, value: position, format: .number.grouping(.never).precision(.fractionLength(0...2)))
                    .focused($editing)
                    .labelsHidden().multilineTextAlignment(.trailing)
                    .accessibilityLabel(label + " for " + channel)
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: adjust(1)
                        case .decrement: adjust(-1)
                        @unknown default: break
                        }
                    }
                    .shortcutField(id)
                    .frame(width: 58)
                    .background(ShortcutFocus(name: id + ".slider", label: label, focused: $editing, adjust: adjust).accessibilityHidden(true))
                    .disabled(!editable)
            }
            if kind == .pan {
                let slider = Binding(get: { position.wrappedValue }, set: {
                    position.wrappedValue = ($0 * 10).rounded() / 10
                })
                Slider(value: slider, in: limits, neutralValue: 0, label: { Text("Pan") },
                       ticks: { SliderTick(0) }, onEditingChanged: gesture)
                    .labelsHidden().accessibilityHidden(true)
            }
        }
        // A scroll gesture can move a field or a tracked slider out of
        // view while it still owns the edited value and its undo boundary.
        .onChange(of: editing || original != nil) { _, active in inUse = active }
    }

    private func gesture(_ editing: Bool) {
        if editing { original = value }
        else {
            if editable, let drag, let original { set(drag, original) }
            drag = nil
            original = nil
        }
    }

    private func adjust(_ direction: Double) {
        guard editable else { return }
        let next = ((value * 10).rounded() + direction) / 10
        set(min(limits.upperBound, max(limits.lowerBound, next)), value)
    }
}

extension MixerFader where Meters == EmptyView {
    init(kind: Kind, id: String, channel: String, value: Double, inUse: Binding<Bool>, set: @escaping (Double, Double) -> Void) {
        self.init(kind: kind, id: id, channel: channel, value: value, inUse: inUse, set: set, meters: { EmptyView() })
    }
}

/// AppKit supplies a genuine vertical slider, including its mouse tracking
/// and keyboard behaviour. Bracket the native tracking loop so that undo
/// captures the starting position instead of every mouse movement.
private struct VerticalGain: NSViewRepresentable {
    @Binding var value: Double
    let limits: ClosedRange<Double>
    let adjust: (Double) -> Void
    let editing: (Bool) -> Void

    final class Slider: NSSlider {
        var owner: VerticalGain?
        override func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            owner?.editing(true)
            defer { owner?.editing(false) }
            super.mouseDown(with: event)
        }

        override func keyDown(with event: NSEvent) {
            guard isEnabled else { return }
            switch event.keyCode {
            case 123, 125: owner?.adjust(-1)
            case 124, 126: owner?.adjust(1)
            default: super.keyDown(with: event)
            }
        }

        @objc func changed() { owner?.value = (doubleValue * 10).rounded() / 10 }
    }

    func makeNSView(context: Context) -> Slider {
        let slider = Slider()
        slider.isVertical = true
        slider.isContinuous = true
        slider.controlSize = .regular
        slider.minValue = limits.lowerBound
        slider.maxValue = limits.upperBound
        slider.target = slider
        slider.action = #selector(Slider.changed)
        slider.setContentHuggingPriority(.defaultLow, for: .vertical)
        return slider
    }

    func updateNSView(_ slider: Slider, context: Context) {
        slider.owner = self
        slider.isEnabled = context.environment.isEnabled
        slider.doubleValue = value
    }
}
