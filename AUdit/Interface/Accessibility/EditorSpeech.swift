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

/// Keep routine feedback separate from requested readings and faults.
/// No policy here changes system VoiceOver settings or audio routing.
@MainActor final class EditorSpeech {
    enum Policy {
        static let detailed = "speech.detailedConfirmations"
        static let coalesce = "speech.coalesceUpdates"
        static let quiet = "speech.quietPlayback"
        static let priority = "speech.prioritiseRecording"
    }

    private var lastRoutine: (message: String, time: TimeInterval)?
    private var lastUrgent = -Double.infinity
    private(set) var recordingFaults = [String]()
    var lastRecordingFault: String? { recordingFaults.last }
    private var recordingWarnings = Set<String>()

    private func quiet(_ state: SpeechTransport) -> Bool {
        (state == .playing || state == .winding) && defaults.bool(forKey: Policy.quiet)
    }

    private func routine(_ message: String, state: SpeechTransport, priority: NSAccessibilityPriorityLevel = .medium) {
        guard !quiet(state), voiceOverEnabled() else { return }
        let time = now()
        if defaults.bool(forKey: Policy.coalesce), let lastRoutine, lastRoutine.message == message,
           time - lastRoutine.time < 0.5 { return }
        lastRoutine = (message, time)
        post(message, priority)
    }

    /// The capture log timestamps each occurrence. The same warning on
    /// another track or channel is a separate problem. Keep those names in
    /// the key, and ignore only the leading, localised elapsed time.
    nonisolated static func recordingIssue(_ message: String) -> String {
        guard let separator = message.range(of: " · ") else { return message }
        let prefix = message[..<separator.lowerBound]
        guard prefix.filter(\.isNumber).count >= 6, !prefix.contains(where: \.isLetter) else { return message }
        return String(message[separator.upperBound...])
    }

    /// The capture models supply cumulative warnings on the main actor.
    /// Announce each new issue once per take, without cancelling the final
    /// position still due on key-up. Retain it for a requested Edit Status.
    func inputWarnings(_ warnings: [String]) {
        let fresh = warnings.filter { !$0.isEmpty && recordingWarnings.insert(Self.recordingIssue($0)).inserted }
        guard !fresh.isEmpty else { return }
        recordingFaults.append(contentsOf: fresh)
        guard voiceOverEnabled() else { return }
        // A source-specific clipping warning already describes this meter
        // peak. Honour the repeat interval before a generic meter reminder.
        if fresh.contains(where: { $0.hasSuffix(RecordingSignalWarnings.Kind.fullScale.rawValue) }) {
            lastMeter = now()
            lastClip[RecordingMeters.speechName] = lastMeter
        }
        let message = fresh.joined(separator: " ")
        let urgent = defaults.object(forKey: Policy.priority) as? Bool ?? true
        if urgent { lastUrgent = now() }
        post(message, urgent ? .high : .medium)
    }

    func recordingFault(_ message: String) {
        inputWarnings([message])
    }

    func beginRecording() {
        recordingFaults.removeAll(keepingCapacity: true)
        recordingWarnings.removeAll(keepingCapacity: true)
        lastUrgent = -.infinity
        resetMeterAnnouncements()
    }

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
             // Tests that check speech supply their own sink. Neither the
             // background host nor foreground automation should interrupt
             // the owner's VoiceOver session with real announcements.
             #if !AUDIT_INTERACTIVE_TESTS
             guard Bundle.main.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true else { return }
             NSAccessibility.post(element: NSApp.keyWindow ?? NSApp as Any, notification: .announcementRequested,
                                  userInfo: [.announcement: text, .priority: priority.rawValue])
             #endif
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
        let detail = defaults.bool(forKey: Policy.detailed)
        let timed = defaults.bool(forKey: "announceTimes")
        var message = positionText(timed ? title : title + " set", frame: frame, rate: rate, includeTime: timed)
        // The time field can itself already be a frame count.
        if detail && !(timed && defaults.string(forKey: "spokenTimeUnits") == "frames") {
            message += ", frame " + frame.formatted()
        }
        routine(message, state: state)
    }

    func didDelete(state: SpeechTransport = .paused, frames: Int? = nil, ripple: Bool? = nil) {
        cancelSeek()
        guard SpeechEvent.deletion.enabled(in: state, defaults: defaults) else { return }
        var message = "Selection deleted"
        if defaults.bool(forKey: Policy.detailed), let frames, let ripple {
            message += ", " + frames.formatted() + (frames == 1 ? " frame" : " frames")
            message += ripple ? ", gap closed" : ", silence left in place"
        }
        routine(message, state: state)
    }

    func markerAddedText(frame: Int, rate: Double) -> String {
        guard defaults.bool(forKey: "announceTimes") else {
            return defaults.bool(forKey: Policy.detailed) ? "Marker added at frame " + frame.formatted() : "Marker added"
        }
        let time = EditorTime.spoken(frame, rate: rate, units: defaults.string(forKey: "spokenTimeUnits") ?? "seconds",
                                     precision: defaults.object(forKey: "spokenPrecision") as? Int ?? 3)
        return "Marker added at \(time)"
    }

    func didSeek(frame: Int, rate: Double, input: SeekInput, state: SpeechTransport = .paused) {
        guard !quiet(state), SpeechEvent.position.enabled(in: state, defaults: defaults), voiceOverEnabled() else { cancelSeek(); return }
        let time = now()
        if input == .discrete {
            pending = nil
            routine(positionText("Playhead", frame: frame, rate: rate), state: state, priority: .high)
            lastSeekTime = time
            lastSeekFrame = frame
            return
        }
        // Dragging usually produces only a final position. Key repeats can also speak on an
        // interval when the user enables it.
        pending = (input, frame, rate, state)
        let interval = defaults.double(forKey: "heldSeekSeconds")
        if case .repeatingKey = input, interval > 0, time - lastSeekTime >= interval, lastSeekFrame != frame {
            routine(positionText("Playhead", frame: frame, rate: rate), state: state, priority: .high)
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
        // Never let an automatically polled level immediately displace
        // the warning. Requested readings bypass this suppression entirely.
        guard includeLevel, !quiet(state), time - lastUrgent >= 1,
              SpeechEvent.meter.enabled(in: state, defaults: defaults) else { return }
        let interval = TransportPreferences.seconds("spokenMeterSeconds", fallback: 3, defaults: defaults)
        if time - lastMeter >= interval {
            lastMeter = time
            routine(name + ", " + (reading() ?? (ChannelLevels.label(peak) + " dBFS")), state: state)
        }
    }

    func report(_ event: SpeechEvent, state: SpeechTransport, text: String) {
        guard event.enabled(in: state, defaults: defaults) else { return }
        if event == .clipping { speak(text) }
        else { routine(text, state: state) }
    }

    /// Routine errors stay with their document. A fault already announced
    /// during recording is still visible in the strip and Edit Status.
    func warning(_ message: String, in document: NSDocument?) {
        guard voiceOverEnabled(), !recordingWarnings.contains(Self.recordingIssue(message)) else { return }
        if let document, !document.windowControllers.contains(where: { $0.window?.isKeyWindow == true }) { return }
        post(message, .medium)
    }

    func speak(_ text: String) {
        cancelSeek()
        if voiceOverEnabled() { post(text, .medium) }
    }
}
