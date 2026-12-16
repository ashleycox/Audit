import Foundation

/// The curve is part of the edit. Mixer, preview and peak cache must never reread
/// preferences for an existing clip, including when a split retains a partial ramp.
enum ClipFadeShape: String, Codable, Sendable {
    case linear, logarithmic, equalPower

    func amplitude(_ progress: Double) -> Double {
        if progress <= 0 { return 0 }
        if progress >= 1 { return 1 }
        switch self {
        case .linear: return progress
        case .logarithmic: return pow(10, 8 * (progress - 1)) // -160 dB to unity, as in Fade In
        case .equalPower: return sin(progress * .pi / 2)
        }
    }
}

struct FadeDefaults {
    let fadeIn: Double
    let fadeOut: Double
    let logIn: Bool
    let logOut: Bool
    let bracketOverlap: Double
    let bracketPower: Bool
    let clipboardOverlap: Double
    let timelineOverlap: Double
    let clipboardPower: Bool
    let timelinePower: Bool
    let shorten: Bool

    init(defaults: UserDefaults) {
        func seconds(_ key: String, _ fallback: Double) -> Double {
            guard let value = defaults.object(forKey: key) as? Double, value.isFinite, value >= 0 else { return fallback }
            return min(value, 3_600)
        }
        // Zero means use the complete selection for an explicit waveform fade.
        // On a new timeline clip it preserves the original, unfaded edge.
        fadeIn = seconds("fade.in", 0)
        fadeOut = seconds("fade.out", 0)
        logIn = defaults.bool(forKey: "fade.logIn")
        logOut = defaults.bool(forKey: "fade.logOut")
        bracketOverlap = seconds("fade.bracketOverlap", 0.01)
        bracketPower = defaults.object(forKey: "fade.bracketPower") as? Bool ?? true
        clipboardOverlap = seconds("fade.clipboardOverlap", 1)
        timelineOverlap = seconds("fade.timelineOverlap", 0.01)
        clipboardPower = defaults.object(forKey: "fade.clipboardPower") as? Bool ?? true
        timelinePower = defaults.bool(forKey: "fade.timelinePower")
        shorten = defaults.object(forKey: "fade.shorten") as? Bool ?? true
    }
}
