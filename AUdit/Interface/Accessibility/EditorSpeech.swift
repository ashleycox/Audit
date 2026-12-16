import AppKit

enum EditorTime {
    static func string(frame: Int, rate: Double) -> String {
        guard rate > 0 else { return "0:00.000" }
        return Duration.seconds(Double(frame) / rate).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, fractionalSecondsLength: 3)))
    }

    static func spoken(_ frame: Int, rate: Double, units: String, precision: Int = 3) -> String {
        if units == "frames" { return frame == 1 ? "1 frame" : "\(frame.formatted()) frames" }
        let seconds = rate > 0 ? Double(frame) / rate : 0
        let number = seconds.formatted(.number.precision(.fractionLength(0...min(6, max(0, precision)))))
        return number == 1.formatted() ? "1 second" : "\(number) seconds"
    }
}

@MainActor final class EditorSpeech {
    enum SeekInput: Equatable {
        case discrete
        case repeatingKey(UInt16)
        case dragging

        init(keyDown event: NSEvent?) {
            if let event, event.type == .keyDown, event.isARepeat, event.window is DocumentWindow { self = .repeatingKey(event.keyCode) }
            else { self = .discrete }
        }
    }

    private var pending: (input: SeekInput, frame: Int, rate: Double, state: SpeechTransport)?
    var positionContext: ((Int, SpokenField) -> String?)?
    private var lastSeekTime = -Double.infinity
    private var lastSeekFrame: Int?
    private var lastClip: [String: TimeInterval] = [:]
    private var lastMeter = -Double.infinity
    private let now: () -> TimeInterval
    private let defaults: UserDefaults
    private let voiceOverEnabled: () -> Bool
    private let post: (String, NSAccessibilityPriorityLevel) -> Void

    init(defaults: UserDefaults = .standard,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         voiceOverEnabled: @escaping () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled },
         post: @escaping (String, NSAccessibilityPriorityLevel) -> Void = { text, priority in
             NSAccessibility.post(element: NSApp.keyWindow ?? NSApp as Any, notification: .announcementRequested,
                                  userInfo: [.announcement: text, .priority: priority.rawValue])
         }) {
        self.now = now
        self.defaults = defaults
        self.voiceOverEnabled = voiceOverEnabled
        self.post = post
    }

    // Share the preference source and announcement sink, but give the new editor independent
    // hold and throttling state.
    func forAnotherEditor(using store: UserDefaults? = nil) -> EditorSpeech {
        EditorSpeech(defaults: store ?? defaults, now: now, voiceOverEnabled: voiceOverEnabled, post: post)
    }

    func read(_ title: String, frames: Int, rate: Double, contextFrame: Int? = nil) {
        speak(positionText(title, frame: frames, rate: rate, contextFrame: contextFrame))
    }

    // Read context in the chosen order, with optional details resolved at the supplied
    // frame. Callers can still report a position while omitting time.
    func positionText(_ title: String, frame: Int, rate: Double, includeTime: Bool = true, contextFrame: Int? = nil,
                      context: ((Int, SpokenField) -> String?)? = nil) -> String {
        let fields = SpokenField.ordered(defaults.string(forKey: "spokenFieldOrder"))
        let parts = fields.compactMap { field -> String? in
            if field == .time {
                guard includeTime else { return nil }
                return EditorTime.spoken(frame, rate: rate, units: defaults.string(forKey: "spokenTimeUnits") ?? "seconds",
                                         precision: defaults.object(forKey: "spokenPrecision") as? Int ?? 3)
            }
            guard defaults.bool(forKey: field.preference) else { return nil }
            return (context ?? positionContext)?(contextFrame ?? frame, field)
        }
        return ([title] + parts).joined(separator: ", ")
    }

    func didMark(start: Bool, frame: Int, rate: Double, state: SpeechTransport = .paused) {
        cancelSeek()
        guard (start ? SpeechEvent.start : .finish).enabled(in: state, defaults: defaults) else { return }
        let title = start ? "Selection start" : "Selection finish"
        if defaults.bool(forKey: "announceTimes") { read(title, frames: frame, rate: rate) }
        else { speak(positionText(title + " set", frame: frame, rate: rate, includeTime: false)) }
    }

    func didDelete(state: SpeechTransport = .paused) {
        cancelSeek()
        if SpeechEvent.deletion.enabled(in: state, defaults: defaults) { speak("Selection deleted") }
    }

    func markerAddedText(frame: Int, rate: Double) -> String {
        guard defaults.bool(forKey: "announceTimes") else { return "Marker added" }
        let time = EditorTime.spoken(frame, rate: rate, units: defaults.string(forKey: "spokenTimeUnits") ?? "seconds",
                                     precision: defaults.object(forKey: "spokenPrecision") as? Int ?? 3)
        return "Marker added at \(time)"
    }

    func didSeek(frame: Int, rate: Double, input: SeekInput, state: SpeechTransport = .paused) {
        guard SpeechEvent.position.enabled(in: state, defaults: defaults), voiceOverEnabled() else { cancelSeek(); return }
        let time = now()
        if input == .discrete {
            pending = nil
            post(positionText("Playhead", frame: frame, rate: rate), .high)
            lastSeekTime = time
            lastSeekFrame = frame
            return
        }
        // Dragging usually produces only a final position. Key repeats can also speak on an
        // interval when the user enables it.
        pending = (input, frame, rate, state)
        let interval = defaults.double(forKey: "heldSeekSeconds")
        if case .repeatingKey = input, interval > 0, time - lastSeekTime >= interval, lastSeekFrame != frame {
            post(positionText("Playhead", frame: frame, rate: rate), .high)
            lastSeekTime = time
            lastSeekFrame = frame
        }
    }

    // Only finish a pending seek for the matching input kind. An older release should not
    // flush a pending announcement from another input.
    func finishSeek(_ input: SeekInput) {
        guard let pending, pending.input == input else { return }
        self.pending = nil
        if lastSeekFrame != pending.frame {
            didSeek(frame: pending.frame, rate: pending.rate, input: .discrete, state: pending.state)
        }
    }

    func cancelSeek() { pending = nil; lastSeekFrame = nil }

    func resetMeterAnnouncements() {
        lastClip.removeAll()
        lastMeter = -.infinity
    }

    func reportMeter(peak: Float, name: String, state: SpeechTransport, includeLevel: Bool = true,
                     reading: @autoclosure () -> String? = nil) {
        guard voiceOverEnabled() else { return }
        let time = now()
        if peak >= 1, SpeechEvent.clipping.enabled(in: state, defaults: defaults) {
            let repeatInterval = defaults.double(forKey: "clippingRepeatSeconds")
            if lastClip[name].map({ repeatInterval > 0 && time - $0 >= repeatInterval }) ?? true {
                lastClip[name] = time
                lastMeter = time
                post(name + " clipped", .medium)
                return
            }
        }
        guard includeLevel, SpeechEvent.meter.enabled(in: state, defaults: defaults) else { return }
        let interval = TransportPreferences.seconds("spokenMeterSeconds", fallback: 3, defaults: defaults)
        if time - lastMeter >= interval {
            lastMeter = time
            post(name + ", " + (reading() ?? (ChannelLevels.label(peak) + " dBFS")), .medium)
        }
    }

    func report(_ event: SpeechEvent, state: SpeechTransport, text: String) {
        if event.enabled(in: state, defaults: defaults) { speak(text) }
    }

    func speak(_ text: String) {
        cancelSeek()
        if voiceOverEnabled() { post(text, .medium) }
    }
}
