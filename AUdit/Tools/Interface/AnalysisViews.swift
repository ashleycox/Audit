import SwiftUI

struct AmplitudeStatisticsView: View {
    let clip: AudioClip
    let selection: Range<Int>
    let job: ToolWork
    var dismiss: (() -> Void)?
    @State private var entireFile = false
    @State private var results: [ChannelStatistics] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Analyse", selection: $entireFile) {
                Text("Selection").tag(false).disabled(selection.isEmpty)
                Text("Entire File").tag(true)
            }.pickerStyle(.segmented).disabled(job.running)
            List {
                ForEach(results.indices, id: \.self) { index in
                    let channel = results[index]
                    Section("Channel \(index + 1)") {
                        // Suppress numerical readouts when the channel has no finite values. The
                        // separate invalid-sample count still explains the absence.
                        if channel.valid > 0 {
                            LabeledContent("Peak", value: decibels(channel.peak))
                            LabeledContent("First peak at", value: "\(EditorTime.string(frame: channel.peakFrame, rate: clip.sampleRate)) · frame \(channel.peakFrame)")
                            LabeledContent("RMS level", value: decibels(channel.rms))
                            LabeledContent("Minimum sample", value: sample(channel.minimum))
                            LabeledContent("Maximum sample", value: sample(channel.maximum))
                            LabeledContent("Mean / DC offset", value: sample(channel.mean))
                            LabeledContent("Samples at or above full scale", value: channel.fullScale.formatted())
                        }
                        if channel.invalid > 0 { LabeledContent("Nonfinite samples", value: channel.invalid.formatted()) }
                    }
                }
            }.textSelection(.enabled)
            ToolResults(job: job)
            if let dismiss {
                HStack {
                    Spacer()
                    Button("Done", action: dismiss).keyboardShortcut(.cancelAction)
                }
            }
        }.padding(16).frame(minWidth: 380, minHeight: 300)
            .onAppear { entireFile = selection.isEmpty; analyse() }
            .onChange(of: entireFile) { _, _ in analyse() }
    }

    private func analyse() {
        let interval = entireFile || selection.isEmpty ? 0..<clip.frameCount : selection
        job.run(count: 1) { work in
            work.activity = "Measuring audio"
            results = try await SoundAnalysis.statistics(clip, range: interval)
        }
    }
    private func sample(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...8))) }
    private func decibels(_ value: Double) -> String {
        value == 0 ? "−∞ dBFS" : (20 * log10(value)).formatted(.number.precision(.fractionLength(2))) + " dBFS"
    }
}

struct CompareAudioView: View {
    let job: ToolWork
    @State private var first: URL?
    @State private var second: URL?
    @State private var comparison: AudioComparison?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading) {
                source("First file", url: $first)
                source("Second file", url: $second)
            }.disabled(job.running)
            Divider()
            if let r = comparison {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(r.identical ? "The decoded samples match." :
                             r.comparable ? "The decoded audio differs." : "The channel counts or sample rates differ.")
                            .font(.headline)
                        LabeledContent("Sample rates", value: "\(r.firstRate.formatted()) / \(r.secondRate.formatted()) Hz")
                        LabeledContent("Channels", value: "\(r.firstChannels) / \(r.secondChannels)")
                        LabeledContent("Lengths (frames)", value: "\(r.firstFrames.formatted()) / \(r.secondFrames.formatted())")
                        if r.comparable {
                            LabeledContent("Different samples in common range", value: r.differingSamples.formatted())
                            if let frame = r.firstDifference {
                                LabeledContent("First difference", value: "Frame \(frame.formatted())")
                                if let channel = r.firstChannel { LabeledContent("Channel", value: (channel + 1).formatted()) }
                            }
                            LabeledContent("Maximum absolute difference", value: r.peakDifference.formatted(.number.precision(.significantDigits(1...8))))
                        }
                    }.textSelection(.enabled)
                }
            }
            Spacer()
            ToolResults(job: job)
            HStack {
                Spacer()
                Button("Compare") {
                    guard let first, let second else { return }
                    job.run(count: 1) { work in
                        work.activity = "Comparing decoded samples"
                        comparison = try await SoundFileTools.compare(first, with: second)
                    }
                }.keyboardShortcut(.defaultAction).disabled(first == nil || second == nil || job.running)
            }
        }.padding(16).frame(minWidth: 390, minHeight: 280)
    }

    private func source(_ label: String, url: Binding<URL?>) -> some View {
        GridRow {
            Text(label)
            Button(url.wrappedValue?.lastPathComponent ?? "Choose File…") {
                ToolPanels.audioFiles(multiple: false) { selection in url.wrappedValue = selection.first; comparison = nil }
            }
            .accessibilityLabel("Choose " + label.lowercased())
            .accessibilityValue(url.wrappedValue?.path ?? "No file selected")
            .helpTag(url.wrappedValue?.path ?? label)
        }
    }
}
