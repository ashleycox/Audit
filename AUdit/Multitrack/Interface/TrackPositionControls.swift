import AppKit
import SwiftUI

enum TrackPositionAxis {
    case pan, depth

    var title: String { self == .pan ? "Pan" : "Depth" }
    var lower: String { self == .pan ? "Left" : "Near (front)" }
    var upper: String { self == .pan ? "Right" : "Far (back)" }
    var range: ClosedRange<Double> { self == .pan ? -1...1 : 0...1 }
    var key: String { self == .pan ? "track.pan" : "track.depth" }
    var name: String { title + ", " + lower + " to " + upper }
    var reset: String { self == .pan ? "Centre" : "Near" }
    var confirmation: String { self == .pan ? "Pan centred" : "Depth set to near" }
}

struct TrackPositionField: NSViewRepresentable {
    let axis: TrackPositionAxis
    @Binding var value: Double

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.bezelStyle = .roundedBezel
        field.alignment = .right
        field.delegate = context.coordinator
        field.setAccessibilityLabel(axis.name + ", percent")
        field.cell?.setAccessibilityLabel(axis.name + ", percent")
        field.setAccessibilityIdentifier(axis.key + ".percent")
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.owner = self
        field.isEnabled = context.environment.isEnabled
        // Leave the typed text intact during AppKit editing. Update the formatted value when the
        // field no longer owns its field editor.
        if field.currentEditor() == nil { field.stringValue = displayValue }
    }

    private var displayValue: String { (value * 100).formatted(.number.precision(.fractionLength(0...1))) }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var owner: TrackPositionField
        init(_ owner: TrackPositionField) { self.owner = owner }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField,
                  let input = try? Double(field.stringValue, format: .number), input.isFinite else { return }
            owner.value = min(owner.axis.range.upperBound, max(owner.axis.range.lowerBound, input / 100))
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            (notification.object as? NSTextField)?.stringValue = owner.displayValue
        }
    }
}

struct TrackPositionSlider: NSViewRepresentable {
    let axis: TrackPositionAxis
    @Binding var value: Double

    func makeCoordinator() -> Coordinator { Coordinator($value) }

    func makeNSView(context: Context) -> NSSlider {
        let slider = AdjustableSlider()
        slider.cell = AdjustableCell()
        slider.minValue = axis.range.lowerBound
        slider.maxValue = axis.range.upperBound
        slider.doubleValue = value
        slider.target = context.coordinator
        slider.action = #selector(Coordinator.changed(_:))
        slider.setAccessibilityLabel(axis.name)
        slider.cell?.setAccessibilityLabel(axis.name)
        slider.setAccessibilityIdentifier(axis.key + ".slider")
        slider.isContinuous = true
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.value = $value
        slider.isEnabled = context.environment.isEnabled
        slider.doubleValue = value
        slider.setAccessibilityValueDescription(value.formatted(.percent.precision(.fractionLength(0...1))))
    }

    private final class AdjustableCell: NSSliderCell {
        override func accessibilityPerformIncrement() -> Bool { controlView?.accessibilityPerformIncrement() ?? false }
        override func accessibilityPerformDecrement() -> Bool { controlView?.accessibilityPerformDecrement() ?? false }
    }

    private final class AdjustableSlider: NSSlider {
        override func accessibilityPerformIncrement() -> Bool { adjust(0.01) }
        override func accessibilityPerformDecrement() -> Bool { adjust(-0.01) }

        private func adjust(_ change: Double) -> Bool {
            guard isEnabled, let action else { return false }
            doubleValue = min(maxValue, max(minValue, doubleValue + change))
            return sendAction(action, to: target)
        }
    }

    @MainActor final class Coordinator: NSObject {
        var value: Binding<Double>
        init(_ value: Binding<Double>) { self.value = value }
        @objc func changed(_ slider: NSSlider) { value.wrappedValue = slider.doubleValue }
    }
}
