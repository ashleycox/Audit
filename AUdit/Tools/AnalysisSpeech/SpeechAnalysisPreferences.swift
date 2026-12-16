import Speech
import SwiftUI
import Translation

struct SpeechAnalysisPreferences {
    enum Key {
        static let language = "analysisSpeechLocale"
        static let target = "analysisTranslationLanguage"
        static let sensitivity = "analysisSpeechSensitivity"
        static let confidence = "analysisSoundConfidence"
        static let roomTone = "analysis.roomToneCeiling"
        static let live = "analysisLiveCaptions"
        static let follow = "analysisCaptionFollow"
        static let appearance = "analysisSystemCaptionStyle"
    }
    var defaults: UserDefaults = .standard
    var locale: Locale { Locale(identifier: defaults.string(forKey: Key.language) ?? Locale.current.identifier) }
    var sensitivity: SpeechDetector.SensitivityLevel {
        switch defaults.string(forKey: Key.sensitivity) {
        case "Low": .low
        case "High": .high
        default: .medium
        }
    }
    var roomToneCeilingDB: Double {
        guard let value = defaults.object(forKey: Key.roomTone) as? Double, value.isFinite else { return -35 }
        return min(0, max(-90, value))
    }
    var minimumConfidence: Double {
        // Treat absent, nonnumeric or nonfinite values as the factory confidence, then clamp valid
        // numbers to the classifier's range.
        guard let value = defaults.object(forKey: Key.confidence) as? Double, value.isFinite else { return 0.6 }
        return min(1, max(0, value))
    }
}

struct SpeechAnalysisSettingsView: View {
    @AppStorage(SpeechAnalysisPreferences.Key.language) private var language = Locale.current.identifier
    @AppStorage(SpeechAnalysisPreferences.Key.target) private var target = "en"
    @AppStorage(SpeechAnalysisPreferences.Key.sensitivity) private var sensitivity = "Medium"
    @AppStorage(SpeechAnalysisPreferences.Key.confidence) private var confidence = 0.6
    @AppStorage(SpeechAnalysisPreferences.Key.roomTone) private var roomTone = -35.0
    @AppStorage(SpeechAnalysisPreferences.Key.live) private var live = false
    @AppStorage(SpeechAnalysisPreferences.Key.follow) private var follow = true
    @AppStorage(SpeechAnalysisPreferences.Key.appearance) private var appearance = true
    @State private var languages: [String] = []
    @State private var targets: [String] = []
    @State private var checking = false
    @State private var speechAssets = ""
    @State private var translationAssets = ""

    var body: some View {
        SettingsSection(.recognition) {
            Picker("Transcription language", selection: $language) {
                ForEach(languages.contains(language) ? languages : [language] + languages, id: \.self) { code in
                    Text(Self.name(code)).tag(code)
                }
            }.settingIdentifier(SpeechAnalysisPreferences.Key.language)
            Picker("Translation language", selection: $target) {
                ForEach(targets.contains(target) ? targets : [target] + targets, id: \.self) { code in
                    Text(Self.name(code)).tag(code)
                }
            }.settingIdentifier(SpeechAnalysisPreferences.Key.target)
            Picker("Speech detection sensitivity", selection: $sensitivity) {
                ForEach(["Low", "Medium", "High"], id: \.self) { Text($0) }
            }.settingIdentifier(SpeechAnalysisPreferences.Key.sensitivity)
            LabeledContent("Minimum sound confidence") {
                Slider(value: $confidence, in: 0...1, step: 0.05).accessibilityLabel("Minimum sound confidence").accessibilityIdentifier(SpeechAnalysisPreferences.Key.confidence)
                Text(confidence.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().fixedSize()
            }.projectSetting(SpeechAnalysisPreferences.Key.confidence)
            LabeledContent("Room tone ceiling") {
                Slider(value: $roomTone, in: -90...0, step: 1).accessibilityLabel("Room tone ceiling").accessibilityIdentifier(SpeechAnalysisPreferences.Key.roomTone)
                Text(roomTone.formatted(.number.precision(.fractionLength(0))) + " dBFS").monospacedDigit().fixedSize()
            }.projectSetting(SpeechAnalysisPreferences.Key.roomTone)
            Toggle("Live captions and history while recording", isOn: $live).settingIdentifier(SpeechAnalysisPreferences.Key.live)
            Toggle("Follow playback in caption editor", isOn: $follow).settingIdentifier(SpeechAnalysisPreferences.Key.follow)
            Toggle("Use system caption appearance", isOn: $appearance).settingIdentifier(SpeechAnalysisPreferences.Key.appearance)
            DisclosureGroup("On-device availability", isExpanded: $checking) {
                LabeledContent("Speech language", value: speechAssets)
                LabeledContent("Translation pair", value: translationAssets)
                LabeledContent("Apple Intelligence", value: AnalysisLanguage.unavailableReason ?? "Ready")
                LabeledContent("Spatial Audio Mix", value: SpatialAudioMix.isSupported ? "Supported on this Mac" : "Unavailable on this Mac")
                if #available(macOS 27, *) { LabeledContent("Musical structure", value: "Available") }
                else { LabeledContent("Musical structure", value: "Requires macOS 27") }
            }.accessibilityIdentifier("analysis.availability")
        }
        .task(id: [String(checking), language, target]) {
            guard checking else { return }
            let input = Locale(identifier: language)
            speechAssets = "Checking…"; translationAssets = "Checking…"
            let info = await Self.assets(input: input, target: target)
            guard !Task.isCancelled else { return }
            speechAssets = info.0; translationAssets = info.1
        }
        .task {
            let modern = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : []
            let legacy = SFSpeechRecognizer.supportedLocales().filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }
            languages = Array(Set((modern + legacy).map(\.identifier))).sorted { Self.name($0) < Self.name($1) }
            targets = await Self.translationTargets().sorted { Self.name($0) < Self.name($1) }
        }
    }
    @concurrent private static func assets(input: Locale, target: String) async -> (String, String) {
        let speech: String
        if SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: input) {
            speech = await SpeechTranscriber.installedLocales.contains(supported) ? "Installed" : "Available to install"
        } else if SFSpeechRecognizer(locale: input)?.supportsOnDeviceRecognition == true { speech = "On-device recogniser available" }
        else { speech = "Unavailable for this language" }
        let targetLanguage = Locale.Language(identifier: target)
        if input.language.languageCode == targetLanguage.languageCode && input.language.script == targetLanguage.script {
            return (speech, "Same language")
        }
        let status = await LanguageAvailability().status(from: input.language, to: targetLanguage)
        switch status {
        case .installed: return (speech, "Installed")
        case .supported: return (speech, "Available to install")
        case .unsupported: return (speech, "Unsupported language pair")
        @unknown default: return (speech, "Unavailable")
        }
    }
    @concurrent private static func translationTargets() async -> [String] {
        await LanguageAvailability().supportedLanguages.map { $0.minimalIdentifier }
    }
    static func name(_ code: String) -> String { Locale.current.localizedString(forIdentifier: code) ?? code }
}
