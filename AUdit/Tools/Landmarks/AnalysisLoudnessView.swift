import SwiftUI

struct AnalysisLoudnessView: View {
    private enum Order: String, CaseIterable {
        case time = "Time", loudestFirst = "Loudest First"
    }

    private enum Passage: Hashable {
        case peak(Int, frame: Int)
        case window(Int)

        var frame: Int {
            // Peaks and measurement windows both carry source frames so either result can position
            // the playhead.
            switch self { case .peak(_, let frame), .window(let frame): frame }
        }
    }

    let report: LoudnessReport
    let channel: Int?
    var recipe: AnalysisRecipe?
    let movePlayhead: (Int) -> Void
    let export: () -> Void
    @State private var order = Order.time
    @State private var selection: Passage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Measured range", value: time(report.range.lowerBound, stop: report.range.upperBound))
            HStack(spacing: 24) {
                LabeledContent("Integrated loudness", value: display(report.integrated, unit: "LUFS"))
                LabeledContent("Loudness range", value: display(report.loudnessRange, unit: "LU"))
            }
            if let recipe { LabeledContent("Target", value: recipe.targetReading(report.integrated)) }
            Picker("Sort by", selection: $order) {
                ForEach(Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu).accessibilityIdentifier("analysis.loudnessOrder")
            List(selection: $selection) {
                Section("True peak by channel") {
                    ForEach(report.truePeaks.indices, id: \.self) { index in
                        let peak = report.truePeaks[index]
                        let name = "Channel \(((channel ?? index) + 1).formatted())"
                        if let level = peak.decibels {
                            row(name, reading: display(level, unit: "dBTP"), frame: peak.frame, stop: nil)
                                .tag(Passage.peak(index, frame: peak.frame))
                        } else {
                            LabeledContent(name, value: "Silence")
                        }
                    }
                }
                Section("Short-term loudness") {
                    if report.windows.isEmpty {
                        Text("Short-term loudness needs at least three seconds and a supported mono through 7.1 layout.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(order == .time ? report.windows : report.loudestFirst) { window in
                            row("Short-term loudness", reading: window.level.map { display($0, unit: "LUFS") } ?? "Silence",
                                frame: window.range.lowerBound, stop: window.range.upperBound)
                                .tag(Passage.window(window.id))
                        }
                    }
                }
            }
            .accessibilityLabel("Loudness and true peak readings").accessibilityIdentifier("analysis.loudnessReadings")
            HStack {
                Button("Move Playhead") { if let selection { movePlayhead(selection.frame) } }
                    .disabled(selection == nil).accessibilityIdentifier("analysis.loudnessMove")
                Spacer()
                Button("Export CSV…", action: export).accessibilityIdentifier("analysis.loudnessExport")
            }
        }
    }

    private func row(_ title: String, reading: String, frame: Int, stop: Int?) -> some View {
        let timing = time(frame, stop: stop)
        return LabeledContent(stop == nil ? "\(title) · \(timing)" : timing, value: reading)
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(timing)")
            .accessibilityValue(reading)
            .accessibilityAction(named: "Move Playhead") { movePlayhead(frame) }
    }

    private func time(_ frame: Int, stop: Int?) -> String {
        let start = EditorTime.string(frame: frame, rate: report.rate)
        return stop.map { "\(start) to \(EditorTime.string(frame: $0, rate: report.rate))" } ?? start
    }

    private func display(_ value: Double?, unit: String) -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(1))) + " " + unit } ?? "Unavailable"
    }
}
