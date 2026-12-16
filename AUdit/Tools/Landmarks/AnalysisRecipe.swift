import Foundation
import Speech

/// A run owns the resolved numeric limits and language codes. A saved
/// recipe can subsequently be renamed, replaced or deleted without
/// changing the criteria on an existing measurement.
struct AnalysisRecipe: Codable, Equatable, Sendable {
    enum Stage: String, CaseIterable, Codable, Sendable {
        case rendered = "With effects"
        case bypass = "Bypass rack and inserts"
    }

    enum Channels: String, CaseIterable, Codable, Sendable {
        case selected = "As selected", all = "All channels", first = "First channel", second = "Second channel"
        func resolve(_ selected: Int?) -> Int? {
            switch self {
            case .selected: selected
            case .all: nil
            case .first: 0
            case .second: 1
            }
        }
    }

    enum Order: String, CaseIterable, Codable, Sendable {
        case time = "Time", confidence = "Highest confidence", category = "Category"
    }

    static let qualityChecks: [AnalysisKind] = [.overload, .dropout, .imbalance, .pause, .levelChange, .roomTone, .measurement]
    static let checks = qualityChecks + [.transcript, .sound]
    static func key(_ kind: AnalysisKind) -> String { "analysis.check." + kind.rawValue }

    let stage: Stage
    let channels: Channels
    let order: Order
    let target: Double
    let tolerance: Double
    let enabled: Set<AnalysisKind>
    let quality: QualityAnalysisSettings
    let language: String
    let sensitivityName: String
    let minimumConfidence: Double
    let processor: String
    let soundSimilarity: Double
    let topicSimilarity: Double
    let window: Double
    let limit: Int
    let words: Int

    var locale: Locale { Locale(identifier: language) }
    var sensitivity: SpeechDetector.SensitivityLevel {
        switch sensitivityName {
        case "Low": .low
        case "High": .high
        default: .medium
        }
    }

    init(_ defaults: UserDefaults) {
        func number(_ key: String, _ fallback: Double, _ limits: ClosedRange<Double>) -> Double {
            guard let value = defaults.object(forKey: "analysis." + key) as? NSNumber,
                  limits.contains(value.doubleValue) else { return fallback }
            return value.doubleValue
        }
        stage = Stage(rawValue: defaults.string(forKey: "analysis.stage") ?? "") ?? .rendered
        channels = Channels(rawValue: defaults.string(forKey: "analysis.channels") ?? "") ?? .selected
        order = Order(rawValue: defaults.string(forKey: "analysis.order") ?? "") ?? .time
        target = number("target", -23, -60...0)
        tolerance = number("tolerance", 1, 0...20)
        enabled = Set(Self.checks.filter { defaults.object(forKey: Self.key($0)) as? Bool ?? true })
        quality = QualityAnalysisSettings(defaults: defaults)
        let speech = SpeechAnalysisPreferences(defaults: defaults)
        language = speech.locale.identifier
        sensitivityName = defaults.string(forKey: SpeechAnalysisPreferences.Key.sensitivity) ?? "Medium"
        minimumConfidence = speech.minimumConfidence
        processor = (SoundFeatureProcessor(rawValue: defaults.string(forKey: "analysis.soundProcessor") ?? "") ?? .automatic).rawValue
        soundSimilarity = number("soundSimilarity", 0.65, 0...1)
        topicSimilarity = number("topicSimilarity", 0.45, 0...1)
        window = number("loudnessWindow", 0.4, 0.05...10)
        limit = Int(number("resultLimit", 24, 1...200))
        words = Int(number("takeWords", 3, 2...8))
    }

    /// The named set goes through the same keys as the ordinary controls.
    /// In a project, these writes go to its private preferences domain.
    func apply(to defaults: UserDefaults) {
        defaults.set(stage.rawValue, forKey: "analysis.stage")
        defaults.set(channels.rawValue, forKey: "analysis.channels")
        defaults.set(order.rawValue, forKey: "analysis.order")
        defaults.set(target, forKey: "analysis.target")
        defaults.set(tolerance, forKey: "analysis.tolerance")
        for check in Self.checks { defaults.set(enabled.contains(check), forKey: Self.key(check)) }
        DetectionTool.pauses.store(quality.pauses, in: defaults)
        defaults.set(quality.dropoutMinimumMS, forKey: "analysis.dropoutMinimumMS")
        defaults.set(quality.overloadMinimumFrames, forKey: "analysis.overloadMinimumFrames")
        defaults.set(quality.transitionDecibels, forKey: "analysis.transitionDecibels")
        defaults.set(quality.imbalanceDecibels, forKey: "analysis.imbalanceDecibels")
        defaults.set(quality.roomToneCeilingDB, forKey: SpeechAnalysisPreferences.Key.roomTone)
        defaults.set(language, forKey: SpeechAnalysisPreferences.Key.language)
        defaults.set(sensitivityName, forKey: SpeechAnalysisPreferences.Key.sensitivity)
        defaults.set(minimumConfidence, forKey: SpeechAnalysisPreferences.Key.confidence)
        defaults.set(processor, forKey: "analysis.soundProcessor")
        defaults.set(soundSimilarity, forKey: "analysis.soundSimilarity")
        defaults.set(topicSimilarity, forKey: "analysis.topicSimilarity")
        defaults.set(window, forKey: "analysis.loudnessWindow")
        defaults.set(limit, forKey: "analysis.resultLimit")
        defaults.set(words, forKey: "analysis.takeWords")
    }

    var valid: Bool {
        var bounded = quality.pauses
        bounded.constrain(for: .pauses)
        return bounded == quality.pauses && (-60...0).contains(target) && (0...20).contains(tolerance)
            && enabled.isSubset(of: Self.checks) && (1...500).contains(quality.dropoutMinimumMS)
            && (1...128).contains(quality.overloadMinimumFrames) && (-90...0).contains(quality.roomToneCeilingDB)
            && (1...60).contains(quality.transitionDecibels) && (1...60).contains(quality.imbalanceDecibels)
            && (0...1).contains(minimumConfidence) && (0...1).contains(soundSimilarity)
            && (0...1).contains(topicSimilarity) && (0.05...10).contains(window) && (1...200).contains(limit)
            && (2...8).contains(words) && SoundFeatureProcessor(rawValue: processor) != nil
            && ["High", "Medium", "Low"].contains(sensitivityName) && !language.isEmpty
    }

    func targetReading(_ integrated: Double?) -> String {
        let specification = "\(target.formatted()) LUFS ±\(tolerance.formatted()) LU"
        guard let integrated else { return specification + " · No integrated reading" }
        let difference = integrated - target
        if abs(difference) <= tolerance { return specification + " · Within tolerance" }
        let delta = abs(difference).formatted(.number.precision(.fractionLength(0...2)))
        return specification + " · " + delta + (difference > 0 ? " LU above target" : " LU below target")
    }
}

struct SavedAnalysisRecipe: Codable, Equatable, Sendable, Identifiable {
    static let key = "analysis.recipes"
    static let selectedKey = "analysis.recipeName"
    var id = UUID()
    let name: String
    let value: AnalysisRecipe

    static func decode(_ data: Data?) -> [Self] {
        guard let data, let rows = try? JSONDecoder().decode([Self].self, from: data),
              Set(rows.map(\.id)).count == rows.count, Set(rows.map { $0.name.lowercased() }).count == rows.count,
              rows.allSatisfy({ !$0.name.isEmpty && $0.value.valid }) else { return [] }
        return rows
    }

    static func label(_ recipe: AnalysisRecipe, in defaults: UserDefaults) -> String {
        let name = defaults.string(forKey: selectedKey) ?? ""
        guard let item = decode(defaults.data(forKey: key)).first(where: { $0.name == name }) else { return "Current settings" }
        return recipe == item.value ? name : name + " (modified)"
    }
}
