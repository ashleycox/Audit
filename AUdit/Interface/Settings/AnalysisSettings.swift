import SwiftUI

struct AnalysisSettings: View {
    @AppStorage("analysis.paneBelowEditor") private var belowEditor = false
    @AppStorage("analysis.announceResults") private var announceResults = true
    @AppStorage("analysis.highlightFinding") private var highlightFinding = true
    @AppStorage("analysis.dialogueFocus") private var focus = false
    // Lead-in and lead-out affect how findings are auditioned. The following thresholds are
    // detector inputs with their own units and defaults.
    @AppStorage("analysis.leadIn") private var leadIn = 0.3
    @AppStorage("analysis.leadOut") private var leadOut = 0.3
    @AppStorage("analysis.pauseSeconds") private var pause = 2.0
    @AppStorage("analysis.quietLevelDB") private var quietLevel = -50.0
    @AppStorage("analysis.dropoutMinimumMS") private var dropout = 5.0
    @AppStorage("analysis.overloadMinimumFrames") private var overload = 1
    @AppStorage("analysis.transitionDecibels") private var transition = 9.0
    @AppStorage("analysis.imbalanceDecibels") private var imbalance = 6.0
    @AppStorage("analysis.soundProcessor") private var processor = SoundFeatureProcessor.automatic.rawValue
    @AppStorage("analysis.soundSimilarity") private var soundScore = 0.65
    @AppStorage("analysis.topicSimilarity") private var topicScore = 0.45
    @AppStorage("analysis.takeWords") private var takeWords = 3
    @AppStorage("analysis.loudnessWindow") private var loudnessWindow = 0.4
    @AppStorage("analysis.resultLimit") private var limit = 24

    var body: some View {
        Form {
            Section("Editor pane") {
                Toggle("Always place analysis below the editor", isOn: $belowEditor)
                    .accessibilityIdentifier("analysis.paneBelowEditor")
                Toggle("Show finding ranges on waveforms and tracks", isOn: $highlightFinding)
                    .accessibilityIdentifier("analysis.highlightFinding")
            }
            Section("VoiceOver") {
                Toggle("Announce completed analyses", isOn: $announceResults)
                    .accessibilityIdentifier("analysis.announceResults")
            }
            Section("Finding auditions") {
                Toggle("Start auditions with Dialogue Focus", isOn: $focus).accessibilityIdentifier("analysis.dialogueFocus")
                value("Lead-in (seconds)", "analysis.leadIn", $leadIn, 0...10, step: 0.1)
                value("Lead-out (seconds)", "analysis.leadOut", $leadOut, 0...10, step: 0.1)
            }
            Section("Search and repeated takes") {
                Picker("Sound similarity processing", selection: $processor) {
                    ForEach(SoundFeatureProcessor.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) }
                }.accessibilityIdentifier("analysis.soundProcessor")
                percent("Sound similarity", "analysis.soundSimilarity", $soundScore)
                percent("Topic similarity", "analysis.topicSimilarity", $topicScore)
                Stepper("Minimum repeated words: \(takeWords)", value: $takeWords, in: 2...8)
                    .accessibilityIdentifier("analysis.takeWords")
                Stepper("Ranked search results: \(limit)", value: $limit, in: 1...200)
                    .accessibilityIdentifier("analysis.resultLimit")
            }
            Section("Recording quality") {
                value("Loudest passage window (seconds)", "analysis.loudnessWindow", $loudnessWindow, 0.05...10, step: 0.05)
                value("Minimum pause (seconds)", "analysis.pauseSeconds", $pause, 0.1...60, step: 0.1)
                value("Quiet passage ceiling (dBFS)", "analysis.quietLevelDB", $quietLevel, -90 ... -12)
                value("Minimum dropout (milliseconds)", "analysis.dropoutMinimumMS", $dropout, 1...500)
                Stepper(value: $overload, in: 1...128) {
                    LabeledContent("Minimum consecutive full-scale frames", value: overload.formatted())
                }.accessibilityLabel("Minimum consecutive full-scale frames").accessibilityValue(overload.formatted())
                    .accessibilityIdentifier("analysis.overloadMinimumFrames")
                value("Significant level change (dB)", "analysis.transitionDecibels", $transition, 1...60)
                value("Channel imbalance (dB)", "analysis.imbalanceDecibels", $imbalance, 1...60)
            }
            SpeechAnalysisSettingsView()
        }.formStyle(.grouped)
    }

    private func percent(_ label: String, _ key: String, _ number: Binding<Double>) -> some View {
        Stepper(value: number, in: 0...1, step: 0.05) {
            LabeledContent(label, value: number.wrappedValue.formatted(.percent))
        }.accessibilityLabel(label)
            .accessibilityValue(number.wrappedValue.formatted(.percent))
            .accessibilityIdentifier(key)
    }

    private func value(_ label: String, _ key: String, _ number: Binding<Double>, _ limits: ClosedRange<Double>, step: Double = 1) -> some View {
        Stepper(value: number, in: limits, step: step) {
            LabeledContent(label, value: number.wrappedValue.formatted(.number.precision(.fractionLength(0...2))))
        }.accessibilityLabel(label)
            .accessibilityValue(number.wrappedValue.formatted(.number.precision(.fractionLength(0...2))))
            .accessibilityIdentifier(key)
    }
}
