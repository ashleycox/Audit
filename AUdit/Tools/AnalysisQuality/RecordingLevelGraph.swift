import Accessibility
import Charts
import SwiftUI

/// VoiceOver can explore the same measured or editable data used to draw the graph.
struct AudioSeriesDescriptor: AXChartDescriptorRepresentable {
    let title: String
    let xLabel: String
    let yLabel: String
    let points: [EnvelopePoint]

    func makeChartDescriptor() -> AXChartDescriptor {
        let samples = points.filter { $0.x.isFinite && $0.y.isFinite }
        func axis(_ name: String, _ values: [Double]) -> AXNumericDataAxisDescriptor {
            let minimum = values.min() ?? 0
            let maximum = values.max() ?? 1
            // Accessibility charts need a nondegenerate axis even when all the samples have the
            // same value.
            return AXNumericDataAxisDescriptor(title: name, range: minimum...(minimum < maximum ? maximum : minimum + 1),
                                               gridlinePositions: []) {
                $0.formatted(.number.precision(.fractionLength(0...3)))
            }
        }
        return AXChartDescriptor(title: title, summary: nil, xAxis: axis(xLabel, samples.map(\.x)),
                                 yAxis: axis(yLabel, samples.map(\.y)), additionalAxes: [],
                                 series: [AXDataSeriesDescriptor(name: title, isContinuous: true,
                                              dataPoints: samples.map { AXDataPoint(x: $0.x, y: $0.y) })])
    }
}

struct RecordingLevelGraph: View {
    let report: RecordingQualityReport
    @State private var peak = false

    private func decibels(_ rms: Double) -> Double { rms.isFinite && rms > 0 ? max(-120, 20 * log10(rms)) : -120 }

    var body: some View {
        let name = peak ? "Sample peak" : "RMS"
        let points = report.envelope.map {
            EnvelopePoint(Double($0.range.lowerBound) / report.sampleRate, decibels(peak ? $0.peak : $0.rms))
        }
        VStack(alignment: .leading, spacing: 8) {
            Picker("Graph measurement", selection: $peak) {
                Text("RMS").tag(false)
                Text("Sample peak").tag(true)
            }.fixedSize().accessibilityIdentifier("analysis.levelGraph.measurement")
            Chart(Array(points.enumerated()), id: \.offset) { _, point in
                if points.count == 1 {
                    PointMark(x: .value("Time (seconds)", point.x), y: .value(name, point.y))
                } else {
                    LineMark(x: .value("Time (seconds)", point.x), y: .value(name, point.y))
                }
            }
            .chartYScale(domain: -120...max(0, points.map(\.y).max() ?? 0))
            .chartXAxisLabel("Time (seconds)")
            .chartYAxisLabel("Level (dBFS)")
            .frame(minHeight: 110, idealHeight: 140)
            .accessibilityChartDescriptor(AudioSeriesDescriptor(title: name + " envelope, floor −120 dBFS",
                xLabel: "Time in seconds", yLabel: name + " in decibels full scale", points: points))
        }
    }
}
