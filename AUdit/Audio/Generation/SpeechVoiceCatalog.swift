import AppKit
import AVFAudio
import Foundation
import Synchronization

struct SpeechVoiceChoice: Identifiable, Sendable {
    let id: String
    let name: String
    let label: String
    var language = ""
}

enum SpeechVoiceCatalog {
    static let didChange = Notification.Name("AUditSpeechVoiceCatalogDidChange")
    private static let appKitPrefix = "appkit:"
    private static let worker = DispatchQueue(label: "AUdit.speech-voices", qos: .userInitiated)
    private struct Cache {
        var revision = 0
        var voices: [SpeechVoiceChoice]?
    }
    private static let cache = Mutex(Cache())
    // Recheck on returning from System Settings as well as when a speech provider sends a notification.
    private static let observeChanges: Void = {
        for name in [AVSpeechSynthesizer.availableVoicesDidChangeNotification, NSApplication.didBecomeActiveNotification] {
            _ = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                cache.withLock { $0.revision &+= 1; $0.voices = nil }
                NotificationCenter.default.post(name: didChange, object: nil)
            }
        }
    }()

    static func appKitIdentifier(_ id: String) -> String? {
        id.hasPrefix(appKitPrefix) ? String(id.dropFirst(appKitPrefix.count)) : nil
    }

    static func name(for identifier: String) -> String? {
        guard !identifier.isEmpty else { return nil }
        if let known = cache.withLock({ $0.voices }) { return known.first { $0.id == identifier }?.name }
        if let rawID = appKitIdentifier(identifier) { return appKitChoice(rawID)?.name }
        return AVSpeechSynthesisVoice(identifier: identifier)?.name
    }

    static func resolve(_ identifier: String) async -> AVSpeechSynthesisVoice? {
        await withCheckedContinuation { result in
            worker.async { result.resume(returning: AVSpeechSynthesisVoice(identifier: identifier)) }
        }
    }

    static func available() async -> [SpeechVoiceChoice] {
        _ = observeChanges
        return await withCheckedContinuation { result in
            // The frameworks synchronously consult the system voice registry. A dispatch
            // worker lets that call block without occupying Swift's cooperative executor.
            worker.async {
                let snapshot = cache.withLock { $0 }
                if let voices = snapshot.voices { result.resume(returning: voices); return }
                let voices = discover()
                cache.withLock { if $0.revision == snapshot.revision { $0.voices = voices } }
                result.resume(returning: voices)
            }
        }
    }

    private static func discover() -> [SpeechVoiceChoice] {
        var choices = AVSpeechSynthesisVoice.speechVoices().map(choice)
        // Prefer AVFAudio when a voice is offered by both frameworks. AppKit-only IDs carry a
        // separate prefix so synthesis can select the matching engine.
        var represented = Set(choices.map(\.id))
        for rawID in Set(AUditAppKitVoiceIdentifiers()) where !represented.contains(rawID) {
            // AppKit's compact voice identifiers can be aliases for an AVFAudio voice.
            if let voice = AVSpeechSynthesisVoice(identifier: rawID) {
                if represented.insert(voice.identifier).inserted { choices.append(choice(voice)) }
                continue
            }
            if let voice = appKitChoice(rawID) { choices.append(voice) }
        }
        return choices.sorted {
            let order = $0.label.localizedStandardCompare($1.label)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    private static func appKitChoice(_ identifier: String) -> SpeechVoiceChoice? {
        guard let info = AUditAppKitVoiceDetails(identifier), var name = info["name"] else { return nil }
        let language = languageName(info["language"] ?? "")
        // AppKit can append the locale a second time when several variants share a name.
        for suffix in [" (" + language + ")", " ((null))"] where name.hasSuffix(suffix) {
            name.removeLast(suffix.count)
        }
        var parts = [name, language].filter { !$0.isEmpty }
        // AppKit does not provide a quality property. Its named variants encode the
        // distinction in the identifiers returned by availableVoices.
        if identifier.hasSuffix(".premium") { parts.append("Premium") }
        if identifier.hasSuffix(".enhanced") { parts.append("Enhanced") }
        let code = info["language"] ?? ""
        return SpeechVoiceChoice(id: appKitPrefix + identifier, name: name, label: parts.joined(separator: " · "),
                                 language: code.replacingOccurrences(of: "_", with: "-"))
    }

    private static func choice(_ voice: AVSpeechSynthesisVoice) -> SpeechVoiceChoice {
        var parts = [voice.name, languageName(voice.language)]
        switch voice.quality {
        case .enhanced: parts.append("Enhanced")
        case .premium: parts.append("Premium")
        default: break
        }
        return SpeechVoiceChoice(id: voice.identifier, name: voice.name, label: parts.joined(separator: " · "),
                                 language: voice.language.replacingOccurrences(of: "_", with: "-"))
    }

    private static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }
}
