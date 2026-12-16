import Foundation

struct EffectPreviewOptions: Sendable {
    let seconds: Double
    let position: String
    let loop: Bool
    var tail: ComparisonOptions.Tail = .limit

    init(defaults: UserDefaults = .standard) {
        seconds = TransportPreferences.seconds("effectPreviewSeconds", fallback: 8, defaults: defaults)
        position = defaults.string(forKey: "effectPreviewPosition") ?? "start"
        loop = defaults.bool(forKey: "effectPreviewLoop")
    }

    func range(count: Int, rate: Double, playhead: Int, maximumSeconds: Double? = nil) -> Range<Int> {
        let length = limit(count: count, rate: rate, maximumSeconds: maximumSeconds).count
        // A playhead near the end can shorten the excerpt while preserving its requested
        // start.
        let start = switch position {
        case "end": count - length
        case "playhead": min(max(0, playhead), max(0, count - 1))
        default: 0
        }
        return start..<(start + min(length, count - start))
    }

    /// A tail is extra output from a delay or reverb, never a tempo
    /// change. Only include the decay if the excerpt reaches the join.
    func outputRange(input: Int, output: Int, rate: Double, playhead: Int) -> Range<Int> {
        let regular = range(count: output, rate: rate, playhead: playhead)
        guard output > input, tail != .limit else { return regular }
        let dry = range(count: input, rate: rate, playhead: playhead)
        return tail == .include && dry.upperBound == input ? dry.lowerBound..<output : dry
    }

    func limit(count: Int, rate: Double, maximumSeconds: Double? = nil) -> Range<Int> {
        let duration = min(seconds, maximumSeconds ?? seconds)
        return 0..<min(count, max(1, Int(exactly: (duration * rate).rounded(.down)) ?? Int.max))
    }
}

enum EffectPreferences {
    static func initial(_ effect: EffectDefinition, channels: Int, named: String? = nil, defaults: UserDefaults) -> [String: Double] {
        let choice = defaults.string(forKey: "effect.start." + effect.title) ?? "last"
        let name = named ?? (choice.hasPrefix("preset.") ? String(choice.dropFirst(7)) : nil)
        var values: [String: Double] = [:]
        if let name {
            values = EffectPresetStore.userPresets(for: effect, defaults: defaults)[name] ?? EffectPresetStore.factory(for: effect)[name] ?? [:]
        } else if choice == "last" {
            values = defaults.dictionary(forKey: "effect.last." + effect.title) as? [String: Double] ?? [:]
        }
        // An explicit preset always wins. A chosen fade duration or
        // curve supersedes remembered controls but leaves its levels alone.
        if name == nil, case .basic(let kind) = effect, kind == .fadeIn || kind == .fadeOut {
            let fade = FadeDefaults(defaults: defaults)
            let rising = kind == .fadeIn
            if defaults.object(forKey: rising ? "fade.in" : "fade.out") != nil {
                values["fadeDuration"] = rising ? fade.fadeIn : fade.fadeOut
            }
            if defaults.object(forKey: rising ? "fade.logIn" : "fade.logOut") != nil {
                values["fadeLaw"] = (rising ? fade.logIn : fade.logOut) ? 1 : 0
            }
        }
        // Overlay saved values on the current defaults. Older presets may omit a control and
        // still need its default for the current channel count.
        return effect.defaults(channels: channels).merging(values) { _, saved in saved }
    }

    static func vendorEditor(_ descriptor: PluginDescriptor, defaults: UserDefaults = .standard) -> Bool {
        let choice = defaults.string(forKey: "plugin.editor." + descriptor.editorID)
            ?? defaults.string(forKey: "plugin.editor." + descriptor.id) ?? "default"
        return choice == "default" ? (defaults.string(forKey: "pluginEditor") ?? "vendor") == "vendor" : choice == "vendor"
    }
}
