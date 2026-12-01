import Foundation
import SwiftUI

enum SpeechTransport: String, CaseIterable {
    case stopped, paused, playing, winding, recording

    init(label: String) {
        switch label {
        case "Stopped": self = .stopped
        case "Playing", "Preparing playback", "Previewing cut", "Previewing crossfade", "Auditioning clip or marker",
             "Auditioning named range", "Looping named range": self = .playing
        case "Rewinding", "Fast-forwarding": self = .winding
        case "Recording": self = .recording
        default: self = .paused
        }
    }
}

enum SpeechEvent: String, CaseIterable {
    case start = "Selection start"
    case finish = "Selection finish"
    case markerAdded = "Markers added"
    case deletion = "Deletion"
    case position = "Playhead movement"
    case transport = "Transport changes"
    case clipping = "Clipping"
    case meter = "Meter readings"

    func key(_ state: SpeechTransport) -> String { "speech.\(state.rawValue).\(rawValue)" }

    func factoryValue(in state: SpeechTransport) -> Bool {
        switch self {
        case .start, .finish, .deletion: true
        case .position: state == .paused || state == .stopped
        default: false
        }
    }

    /// Expand old global switches into per-state overrides before an individual preference can be reset.
    static func migrate(in defaults: UserDefaults) {
        let switches: [(String, [Self])] = [("announceMarkers", [.start, .finish]),
                                             ("announceDeletes", [.deletion]),
                                             ("announceSeekPaused", [.position])]
        for (key, events) in switches where defaults.object(forKey: key) as? Bool == false {
            for event in events {
                // Only write overrides for states that would otherwise be enabled. Preserve
                // explicit settings already saved for those states.
                for state in SpeechTransport.allCases where event.factoryValue(in: state) && defaults.object(forKey: event.key(state)) == nil {
                    defaults.set(false, forKey: event.key(state))
                }
            }
            defaults.removeObject(forKey: key)
        }
    }

    func enabled(in state: SpeechTransport, defaults: UserDefaults) -> Bool {
        if let value = defaults.object(forKey: key(state)) as? Bool { return value }
        switch self {
        case .start, .finish: return defaults.object(forKey: "announceMarkers") as? Bool ?? true
        case .deletion: return defaults.object(forKey: "announceDeletes") as? Bool ?? true
        case .position:
            return [.paused, .stopped].contains(state) && (defaults.object(forKey: "announceSeekPaused") as? Bool ?? true)
        case .markerAdded, .transport, .clipping, .meter: return false
        }
    }
}

struct AnnouncementPreferences: View {
    var defaults = UserDefaults.standard
    var preview: ((SpeechTransport) -> Void)?
    @State private var state = SpeechTransport.paused
    var body: some View {
        Group {
            Picker("Transport state", selection: $state) {
                ForEach(SpeechTransport.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            ForEach(SpeechEvent.allCases, id: \.self) { event in
                SpeechToggle(event: event, state: state, defaults: defaults).id(event.key(state))
            }
            if let preview {
                Button("Hear Announcement Example") { preview(state) }
                    .accessibilityIdentifier("speech.previewEvents")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsReveal)) { notice in
            guard let key = notice.userInfo?["key"] as? String,
                  let requested = SpeechTransport.allCases.first(where: { key.hasPrefix("speech." + $0.rawValue + ".") }) else { return }
            state = requested
        }
    }
}

private struct SpeechToggle: View {
    let event: SpeechEvent
    @AppStorage private var enabled: Bool
    init(event: SpeechEvent, state: SpeechTransport, defaults: UserDefaults) {
        self.event = event
        _enabled = AppStorage(wrappedValue: event.enabled(in: state, defaults: defaults), event.key(state), store: defaults)
    }
    var body: some View { Toggle(event.rawValue, isOn: $enabled) }
}
