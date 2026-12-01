import SwiftUI

struct EffectSpectrumInspector: View {
    let editor: EditorSession
    let fftSize: Int
    let currentPosition: Double?
    @State private var expanded = false
    @State private var channel: Int?
    @State private var position = 0.0
    @State private var frequency = 1000.0
    @State private var spectrum: SpectralProcessor.Analysis?
    @State private var error: String?

    private struct Request: Hashable {
        let channel: Int
        let size: Int
        let position: Double
        let revision: UInt64
        let range: Range<Int>
    }

    var body: some View {
        DisclosureGroup("Inspect Input Spectrum", isExpanded: $expanded) {
            if expanded {
                let channels = editor.selectedChannels
                let selected = channel.flatMap { channels.contains($0) ? $0 : nil } ?? channels.first ?? 0
                let request = Request(channel: selected, size: fftSize, position: currentPosition ?? position,
                                      revision: editor.waveformRevision, range: editor.selection)
                VStack(alignment: .leading, spacing: 8) {
                    if channels.count > 1 {
                        Picker("Analysis channel", selection: Binding(get: { selected }, set: { channel = $0 })) {
                            ForEach(channels, id: \.self) { Text("Channel \($0 + 1)").tag($0) }
                        }.accessibilityIdentifier("effectSpectrum.channel")
                    }
                    if currentPosition == nil {
                        LabeledContent("Analysis position (%)") {
                            Slider(value: $position, in: 0...100).accessibilityLabel("Analysis position").accessibilityIdentifier("effectSpectrum.timeSlider")
                            TextField("Analysis position", value: $position, format: .number).frame(width: 70).accessibilityIdentifier("effectSpectrum.time")
                        }
                    }
                    if let spectrum {
                        trace(spectrum)
                        LabeledContent("Measure frequency (Hz)") {
                            TextField("Measure frequency", value: $frequency, format: .number).frame(width: 90).accessibilityIdentifier("effectSpectrum.frequency")
                        }
                        if let reading = spectrum.measurement(at: frequency) {
                            Text("\(reading.hz.formatted(.number.precision(.fractionLength(0...2)))) Hz, \(reading.db.formatted(.number.precision(.fractionLength(1)))) dBFS")
                                .accessibilityLabel("Measured spectrum level").accessibilityIdentifier("effectSpectrum.reading")
                                .accessibilityValue("\(reading.hz.formatted()) hertz, \(reading.db.formatted(.number.precision(.fractionLength(1)))) decibels full scale")
                        } else { Text("Choose a frequency between zero and \((editor.clip.sampleRate / 2).formatted()) Hz.") }
                    } else if let error { Text(error).foregroundStyle(.red) }
                }
                .task(id: request) {
                    do {
                        let source = editor.clip.sliced(request.range)
                        let result = try await SpectralProcessor.analyze(source, channel: request.channel, size: request.size, percent: request.position)
                        try Task.checkCancellation()
                        spectrum = result
                        error = nil
                    } catch {
                        guard !Task.isCancelled else { return }
                        spectrum = nil
                        self.error = error.localizedDescription
                    }
                }
            }
        }
    }

    // Convert measured FFT bins to plotting coordinates. The frequency and level readouts
    // still use the original measured spectrum.
    /// Keep peaks while bounding the number of interactive VoiceOver graph points.
    private func spectrumPoints(_ result: SpectralProcessor.Analysis) -> [EnvelopePoint] {
        let strideSize = max(1, (result.levels.count + 127) / 128)
        return stride(from: 0, to: result.levels.count, by: strideSize).compactMap { start in
            let end = min(start + strideSize, result.levels.count)
            guard let bin = (start..<end).max(by: { result.levels[$0] < result.levels[$1] }) else { return nil }
            return EnvelopePoint(Double(bin) * result.binWidth, result.levels[bin])
        }
    }

    private func trace(_ result: SpectralProcessor.Analysis) -> some View {
        Canvas { context, size in
            let maximum = log(Double(result.levels.count - 1))
            var line = Path()
            for bin in 1..<result.levels.count {
                let level = min(0, max(-120, result.levels[bin]))
                let point = CGPoint(x: size.width * log(Double(bin)) / maximum, y: -size.height * level / 120)
                if bin == 1 { line.move(to: point) } else { line.addLine(to: point) }
            }
            context.stroke(line, with: .color(.accentColor), lineWidth: 1)
        }
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
        .frame(height: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Input spectrum")
        .accessibilityChartDescriptor(AudioSeriesDescriptor(title: "Input spectrum", xLabel: "Frequency in hertz",
            yLabel: "Level in decibels full scale", points: spectrumPoints(result)))
    }
}
