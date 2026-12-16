import Charts
import SwiftUI

/// Reports the response of the coefficients or gain law that the renderer actually uses.
struct EffectResponseReadout: View {
    let effect: EffectDefinition
    let settings: [String: Double]
    let rate: Double
    let frames: Int
    @State private var expanded = false
    @State private var frequency = 1000.0
    @State private var percent = 50.0

    var body: some View {
        switch effect {
        case .catalog(let kind) where kind == .equalizer || kind == .parametric:
            DisclosureGroup("Inspect EQ Gain", isExpanded: $expanded) {
                if expanded { equalizer(kind) }
            }.accessibilityIdentifier("effect.response.disclosure")
        case .basic(let kind) where kind == .fadeIn || kind == .fadeOut:
            DisclosureGroup("Inspect Fade Gain", isExpanded: $expanded) {
                if expanded { fade(atEnd: kind == .fadeOut) }
            }.accessibilityIdentifier("effect.response.disclosure")
        default: EmptyView()
        }
    }

    @ViewBuilder private func equalizer(_ kind: CatalogEffect) -> some View {
        if let parameters = validatedParameters(kind),
           let filters = try? FilterEffects.equalizerStages(rate: rate, effect: kind, settings: parameters) {
            let maxHz = rate / 2
            let centres = kind == .parametric ? (0..<Int(parameters["bandCount"] ?? 1)).compactMap { index -> Double? in
                let prefix = index == 0 ? "" : "eq.\(index)."
                guard parameters[prefix + "enabled"] == 1,
                      let centre = parameters[prefix + "frequency"], centre < maxHz else { return nil }
                return centre
            } : []
            let minHz = min(20, maxHz / 2, centres.min() ?? maxHz)
            let gain = { (hz: Double) -> Double in
                let angle = 2 * Double.pi * hz / rate
                let response = filters.reduce(parameters["master"] ?? 0) { db, filter in
                    db + 20 * log10(max(Double.leastNormalMagnitude, filter.magnitude(at: angle)))
                }
                return max(-160, response)
            }
            let samples = (0...128).map { minHz * pow(maxHz / minHz, Double($0) / 128) }
            let points = Set(samples + centres).sorted().map { EnvelopePoint($0, gain($0)) }
            VStack(alignment: .leading, spacing: 8) {
                gainChart(points)
                HStack {
                    LabeledContent("Measure at (Hz)") {
                        TextField("Frequency (Hz)", value: $frequency, format: .number)
                            .frame(width: 88).accessibilityIdentifier("effect.response.frequency")
                    }
                    if (0...maxHz).contains(frequency) {
                        let db = gain(frequency)
                        let value = db.formatted(.number.precision(.fractionLength(2)))
                        Text(db == -160 ? value + " dB or lower" : value + " dB")
                            .accessibilityLabel("Equalizer gain")
                            .accessibilityValue(value + (db == -160 ? " decibels or lower" : " decibels"))
                    } else { Text("Enter a frequency up to \(maxHz.formatted()) Hz.") }
                }
            }
        } else { Text("The current EQ settings cannot be applied at this sample rate.") }
    }

    // Check the settings before building a response. Plotted and numeric responses must
    // describe coefficients that can be generated for this format.
    private func validatedParameters(_ kind: CatalogEffect) -> [String: Double]? {
        var result = settings
        for parameter in kind.parameters + kind.additionalParameters(values: settings) {
            let value = settings[parameter.id] ?? parameter.initial
            guard parameter.accepts(value) else { return nil }
            result[parameter.id] = value
        }
        return result
    }

    // Use the renderer's fade curve at a percentage of the selection so the text reading and
    // displayed response describe the same gain law.
    @ViewBuilder private func fade(atEnd: Bool) -> some View {
        let curve = AudioEffects.FadeCurve(fromDB: settings["fromGain"] ?? -160, toDB: settings["toGain"] ?? 0,
                                          logarithmic: settings["fadeLaw"] == 1)
        let last = Double(max(0, frames - 1))
        let span = AudioEffects.FadeSpan(seconds: settings["fadeDuration"] ?? 0, rate: rate, frames: frames, atEnd: atEnd)
        let points = fadePoints(curve, span: span)
        VStack(alignment: .leading, spacing: 8) {
            Chart(Array(points.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Seconds", p.x), y: .value("Gain (%)", p.y))
            }
            .chartXAxisLabel("Time in selection (seconds)").chartYAxisLabel("Gain (%)").frame(height: 100)
            .accessibilityChartDescriptor(AudioSeriesDescriptor(title: "Fade gain", xLabel: "Time in seconds",
                                                               yLabel: "Amplitude gain in percent", points: points))
            LabeledContent("Position in selection (%)") {
                TextField("Position in selection (%)", value: $percent, format: .number)
                    .frame(width: 88).accessibilityIdentifier("effect.response.fadePosition")
            }
            if (0...100).contains(percent) {
                let frame = (last * percent / 100).rounded()
                let amp = span.gain(Int(frame), curve: curve)
                Text("Frame \(Int(frame).formatted()) in selection, gain \(amp.formatted(.percent.precision(.fractionLength(0...3)))).")
            } else { Text("Enter a position from 0 to 100 percent.") }
        }
    }

    private func fadePoints(_ curve: AudioEffects.FadeCurve, span: AudioEffects.FadeSpan) -> [EnvelopePoint] {
        guard !span.range.isEmpty else { return [] }
        var framesToPlot: Set<Int> = [0, frames - 1, max(0, span.range.lowerBound - 1), min(frames - 1, span.range.upperBound)]
        for index in 0...32 {
            let fraction = Double(index) / 32
            framesToPlot.insert(span.range.lowerBound + Int((fraction * Double(span.range.count - 1)).rounded()))
        }
        return framesToPlot.sorted().map { EnvelopePoint(Double($0) / rate, 100 * span.gain($0, curve: curve)) }
    }

    private func gainChart(_ points: [EnvelopePoint]) -> some View {
        Chart(Array(points.enumerated()), id: \.offset) { _, p in
            LineMark(x: .value("Frequency (Hz)", p.x), y: .value("Gain (dB)", p.y))
        }
        .chartXScale(type: .log)
        .chartXAxisLabel("Frequency (Hz)").chartYAxisLabel("Gain (dB)").frame(height: 100)
        .accessibilityChartDescriptor(AudioSeriesDescriptor(title: "EQ gain", xLabel: "Frequency in hertz", yLabel: "Gain in decibels", points: points))
    }
}
