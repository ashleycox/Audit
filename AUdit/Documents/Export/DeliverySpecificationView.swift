import SwiftUI

struct DeliverySpecificationView: View {
    let format: AudioEncoding
    private let correction: ExportCorrection?
    @FocusState private var field: ExportCorrection?
    let save: (DeliverySpecification) -> Void
    @State private var rate: String
    @State private var channels: String
    @State private var loudness: String
    @State private var tolerance: String
    @State private var peak: String

    init(format: AudioEncoding, specification: DeliverySpecification, correction: ExportCorrection? = nil, save: @escaping (DeliverySpecification) -> Void) {
        self.format = format
        self.correction = correction
        self.save = save
        _rate = State(initialValue: specification.sampleRate.map(String.init) ?? "")
        _channels = State(initialValue: specification.channels.map(String.init) ?? "")
        _loudness = State(initialValue: Self.input(specification.loudnessTarget))
        _tolerance = State(initialValue: Self.input(specification.loudnessTolerance))
        _peak = State(initialValue: Self.input(specification.maximumTruePeak))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(format.exportName) Delivery Specification").font(.headline)
                Text("Leave a field empty to skip that requirement. Verification always checks the decoded format, duration and supported markers against the export settings.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Form {
                    TextField("Required sample rate (Hz)", text: $rate)
                        .accessibilityLabel("Required sample rate (Hz)")
                        .accessibilityIdentifier("export.delivery.sampleRate")
                    TextField("Required channel count", text: $channels)
                        .accessibilityLabel("Required channel count")
                        .accessibilityIdentifier("export.delivery.channels")
                    TextField("Target integrated loudness (LUFS)", text: $loudness)
                        .accessibilityLabel("Target integrated loudness (LUFS)")
                        .accessibilityIdentifier("export.delivery.loudness").focused($field, equals: .loudness)
                    TextField("Loudness tolerance (LU)", text: $tolerance)
                        .accessibilityLabel("Loudness tolerance (LU)")
                        .accessibilityIdentifier("export.delivery.tolerance")
                        .disabled(Self.empty(loudness))
                    TextField("Maximum true peak (dBTP)", text: $peak)
                        .accessibilityLabel("Maximum true peak (dBTP)")
                        .accessibilityIdentifier("export.delivery.peak").focused($field, equals: .peak)
                }.formStyle(.columns)
                if specification == nil {
                    Text("Enter a sample rate up to 768,000 Hz, a channel count from 1 to 65,535, loudness from −70 to 0 LUFS, tolerance from 0 to 20 LU, and true peak from −70 to 12 dBTP.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Reset Specification") {
                        rate = ""
                        channels = ""
                        loudness = ""
                        tolerance = Self.input(1)
                        peak = ""
                    }.accessibilityIdentifier("export.delivery.resetSpecification")
                    Button("Save Specification") { if let specification { save(specification) } }
                        .accessibilityIdentifier("export.delivery.saveSpecification")
                        .disabled(specification == nil)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }.onAppear { if let correction { field = correction } }
    }

    private var specification: DeliverySpecification? {
        // Keep the input as text until validation so that clearing an optional requirement is
        // distinct from typing an invalid number.
        let sampleRate = Int(rate.trimmingCharacters(in: .whitespacesAndNewlines))
        let channelCount = Int(channels.trimmingCharacters(in: .whitespacesAndNewlines))
        let target = Self.number(in: loudness)
        let allowedDifference = Self.number(in: tolerance)
        let truePeak = Self.number(in: peak)
        guard Self.empty(rate) || sampleRate != nil,
              Self.empty(channels) || channelCount != nil,
              Self.empty(loudness) || target != nil,
              Self.empty(tolerance) || target == nil || allowedDifference != nil,
              Self.empty(peak) || truePeak != nil else { return nil }
        let value = DeliverySpecification(sampleRate: sampleRate, channels: channelCount, loudnessTarget: target,
                                          loudnessTolerance: target == nil ? 1 : (allowedDifference ?? 1), maximumTruePeak: truePeak)
        return value.isValid ? value : nil
    }

    private static func empty(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private static func number(in text: String) -> Double? {
        guard !empty(text) else { return nil }
        return try? Double(text.trimmingCharacters(in: .whitespacesAndNewlines), format: .number.grouping(.never), lenient: false)
    }

    private static func input(_ value: Double?) -> String {
        value?.formatted(.number.grouping(.never).precision(.fractionLength(0...8))) ?? ""
    }
}
