import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct ConfigurableSpeechTests {
    private let suite = UUID().uuidString
    private let defaults: UserDefaults
    init() throws { defaults = try #require(UserDefaults(suiteName: suite)) }

    @Test func spokenPositionOrdersEnabledDetailsAtTheRequestedPrecision() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        var messages = [String]()
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }) { message, _ in messages.append(message) }
        var clip = try AudioClip.silence(frames: 2000, sampleRate: 1000, channels: 1)
        clip.cuePoints = [.init(frame: 100, name: "First words")]
        let session = EditorSession(clip: clip, displayName: "Speech", speech: speech, defaults: defaults)
        defer { session.close() }
        defaults.set("cue,track,time,channel", forKey: "spokenFieldOrder")
        defaults.set(true, forKey: "spokenContext.cue")
        defaults.set(true, forKey: "spokenContext.track")
        defaults.set(1, forKey: "spokenPrecision")
        // At 1 kHz, frame 1,256 is 1.256 seconds. One-decimal speech should round this to 1.3 and announce
        // the preceding cue and track in the configured order.
        session.seek(to: 1256)
        #expect(messages == ["Playhead, Marker First words, Speech, 1.3 seconds"])
    }

    @Test func heldKeyReadoutsRespectTheIntervalAndReadTheFinalPosition() {
        defer { defaults.removePersistentDomain(forName: suite) }
        var time = 0.0, messages = [String]()
        let speech = EditorSpeech(defaults: defaults, now: { time }, voiceOverEnabled: { true }) { message, _ in messages.append(message) }
        defaults.set("frames", forKey: "spokenTimeUnits")
        defaults.set(0.5, forKey: "heldSeekSeconds")
        speech.didSeek(frame: 0, rate: 10, input: .discrete)
        time = 0.2
        speech.didSeek(frame: 2, rate: 10, input: .repeatingKey(124))
        time = 0.5
        speech.didSeek(frame: 5, rate: 10, input: .repeatingKey(124))
        speech.didSeek(frame: 6, rate: 10, input: .repeatingKey(124))
        speech.finishSeek(.repeatingKey(124))
        #expect(messages == ["Playhead, 0 frames", "Playhead, 5 frames", "Playhead, 6 frames"])
    }

    @Test func repeatedClippingWaitsForTheConfiguredTimeOrAnExplicitReset() {
        defer { defaults.removePersistentDomain(forName: suite) }
        var time = 0.0, messages = [String]()
        let speech = EditorSpeech(defaults: defaults, now: { time }, voiceOverEnabled: { true }) { message, _ in messages.append(message) }
        defaults.set(true, forKey: SpeechEvent.clipping.key(.recording))
        defaults.set(3, forKey: "clippingRepeatSeconds")
        for instant in [0.0, 0.1, 2, 3] {
            time = instant
            speech.reportMeter(peak: 1, name: "Recording input", state: .recording)
        }
        #expect(messages == ["Recording input clipped", "Recording input clipped"])
        speech.resetMeterAnnouncements()
        speech.reportMeter(peak: 1, name: "Recording input", state: .recording)
        #expect(messages.count == 3)
    }

    @Test func activityThresholdControlsMeasuredFramesWithoutChangingThePeak() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        let clip = try AudioClip(samples: [[0, 0.002, 0.1, 0.002, 0]], sampleRate: 5)
        let measured = try await WaveformPeaks.build(clip: clip, range: 0..<5, width: 5, activityDB: -30)
        let channel = try #require(measured.signals.first)
        #expect(channel.firstAboveThreshold == 2 && channel.lastAboveThreshold == 2 && channel.peakFrame == 2)
    }

    @Test func peakHoldExpiresAtTheSelectedInterval() {
        defer { defaults.removePersistentDomain(forName: suite) }
        var meter = MeterHold()
        meter.update(1, at: 0, seconds: 3)
        meter.update(0.5, at: 2.99, seconds: 3)
        #expect(meter.peak == 1)
        meter.update(0.25, at: 3, seconds: 3)
        #expect(meter.peak == 0.25)
        #expect(abs(MeterHold.fraction(0.001, floor: -120) - 0.5) < 0.00001)
    }
}

extension ConfigurableSpeechTests {
    @Test func priorityWarningDoesNotCancelSeekOrBlockRequestedReadings() {
        defer { defaults.removePersistentDomain(forName: suite) }
        var messages: [String] = []
        var priorities: [NSAccessibilityPriorityLevel] = []
        defaults.set(true, forKey: SpeechEvent.meter.key(.recording))
        defaults.set(true, forKey: EditorSpeech.Policy.quiet)
        defaults.set(true, forKey: EditorSpeech.Policy.detailed)
        defaults.set(true, forKey: EditorSpeech.Policy.coalesce)
        let speech = EditorSpeech(defaults: defaults, now: { 5 }, voiceOverEnabled: { true }) { text, priority in
            messages.append(text)
            priorities.append(priority)
        }
        speech.beginRecording()
        speech.didMark(start: true, frame: 10, rate: 48000, state: .playing)
        #expect(messages.isEmpty)
        speech.didMark(start: false, frame: 42, rate: 48000)
        speech.didMark(start: false, frame: 42, rate: 48000)
        speech.didSeek(frame: 48000, rate: 48000, input: .dragging)
        speech.inputWarnings(["No input"])
        speech.inputWarnings(["No input"])
        speech.reportMeter(peak: 0.5, name: "Microphone", state: .recording)
        speech.finishSeek(.dragging)
        speech.read("Selection length", frames: 96000, rate: 48000)
        #expect(messages == ["Selection finish set, frame 42", "No input", "Playhead, 1 second", "Selection length, 2 seconds"])
        #expect(priorities[1] == .high && speech.lastRecordingFault == "No input")
        speech.beginRecording()
        #expect(speech.lastRecordingFault == nil)
        defaults.set(false, forKey: EditorSpeech.Policy.priority)
        speech.recordingFault("No input")
        #expect(priorities.last == .medium)
    }

    @Test func announcementControlsUseIsolatedPreferencesWithoutPlayingASample() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: EditorSpeech.Policy.detailed)
        defaults.set(true, forKey: EditorSpeech.Policy.quiet)
        defaults.set(true, forKey: SpokenField.cue.preference)
        defaults.set(true, forKey: SpokenField.channel.preference)
        try inspectEditSheet(AccessibilitySettings(defaults: defaults).defaultAppStorage(defaults),
                             "announcement-settings", 610, 1640)
    }
}

extension ConfigurableSpeechTests {
    @Test func routineErrorsStayWithTheirDocumentAndNeverReportCancellation() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        var spoken = [String]()
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }) { text, _ in spoken.append(text) }
        let clip = try AudioClip.silence(frames: 2_000, sampleRate: 8_000, channels: 1)
        let session = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { session.close() }
        session.present(CancellationError())
        session.present(CocoaError(.userCancelled))
        session.present(URLError(.cancelled))
        #expect(session.notices.messages.isEmpty && spoken.isEmpty)
        session.playbackError = "Output interrupted."
        session.playbackError = "Output interrupted."
        session.present(TimelineFailure.invalid("Choose another channel."))
        #expect(spoken == ["Output interrupted.", "Choose another channel."])
        #expect(session.notices.messages == spoken)
        session.play(rate: 1, from: 0, until: 10)
        #expect(session.notices.messages == ["Choose another channel."])
        #expect(session.playbackError == nil)
        session.notices.dismiss()
        #expect(session.notices.messages.isEmpty)
    }

    @Test func anInputFaultIsSpokenOnceEvenIfAlsoReportedWhenTheTakeEnds() {
        defer { defaults.removePersistentDomain(forName: suite) }
        var spoken = [String]()
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }) { text, _ in spoken.append(text) }
        speech.beginRecording()
        speech.inputWarnings(["No signal.", "Input interrupted."])
        speech.recordingFault("No signal.")
        speech.warning("Input interrupted.", in: nil)
        let info = EditStatusSnapshot(transport: "Stopped", playhead: 0, range: 0..<1, rate: 8_000,
                                      target: "Mono", lastEdit: nil, warnings: ["No signal."], inputFaults: speech.recordingFaults)
        #expect(info.recordingMessages == ["No signal.", "Input interrupted."])
        #expect(spoken == ["No signal. Input interrupted."])
        speech.beginRecording()
        speech.recordingFault("No signal.")
        #expect(spoken.last == "No signal." && spoken.count == 2)
    }

    @Test func anEffectWarningAppearsInTheProjectThatOwnsThePassage() throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        var spoken = [String]()
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }) { text, _ in spoken.append(text) }
        let timeline = TimelineSession(speech: speech, defaults: defaults, transport: SilentTimelinePlayback())
        defer { timeline.close() }
        let clip = try AudioClip.silence(frames: 2_000, sampleRate: 8_000, channels: 1)
        let passage = EditorSession(clip: clip, displayName: "Passage", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { passage.close() }
        passage.projectTarget = ProjectEffectTarget(session: timeline)
        passage.present(TimelineFailure.invalid("Choose another channel."))
        #expect(timeline.notices.messages == ["Choose another channel."])
        #expect(spoken == timeline.notices.messages && passage.notices.messages.isEmpty)
    }

    @Test func aNamedTrackOverloadSupersedesTheGenericClippingAnnouncement() {
        defer { defaults.removePersistentDomain(forName: suite) }
        var spoken = [String]()
        let speech = EditorSpeech(defaults: defaults, now: { 0 }, voiceOverEnabled: { true }) { text, _ in spoken.append(text) }
        let timeline = TimelineSession(speech: speech, defaults: defaults, transport: SilentTimelinePlayback())
        defer { timeline.close() }
        defaults.set(true, forKey: SpeechEvent.clipping.key(.recording))
        defaults.set(true, forKey: SpeechEvent.meter.key(.recording))
        speech.beginRecording()
        let track = UUID()
        let overload = RecordingReadings(values: [track: 1], overloads: [track])
        let issue = "0:00.400 · Voice · Channel 1: Input reached full scale"
        timeline.applyInputReadings(overload, warnings: [issue])
        #expect(spoken == [issue])
        #expect(timeline.liveWarnings == [issue])
        #expect(timeline.trackLevels == overload.values)
        #expect(timeline.playbackPeakHold.input.clipped)
    }

    @Test func recordingWarningsKeepChannelNamesAndIgnoreChangingTimestamps() {
        defer { defaults.removePersistentDomain(forName: suite) }
        var time = 0.0, spoken = [String]()
        let speech = EditorSpeech(defaults: defaults, now: { time }, voiceOverEnabled: { true }) { text, _ in spoken.append(text) }
        defaults.set(true, forKey: SpeechEvent.clipping.key(.recording))
        defaults.set(3, forKey: "clippingRepeatSeconds")
        speech.beginRecording()
        let first = EditorTime.string(frame: 120, rate: 48_000) + " · Voice · Channel 1: Input reached full scale"
        let later = "1:24,250 · Voice · Channel 1: Input reached full scale"
        let other = "1:24,250 · Guest · Channel 2: Input reached full scale"
        speech.inputWarnings([first])
        speech.reportMeter(peak: 1, name: "Recording input", state: .recording)
        time = 1
        speech.inputWarnings([later, other])
        #expect(spoken == [first, other])
        time = 4
        speech.reportMeter(peak: 1, name: "Recording input", state: .recording)
        #expect(spoken.last == "Recording input clipped")
        let fault = "1:24,310 · Device disconnected."
        speech.inputWarnings([fault])
        speech.recordingFault("Device disconnected.")
        speech.warning("Device disconnected.", in: nil)
        #expect(spoken == [first, other, "Recording input clipped", fault])
        let status = EditStatusSnapshot(transport: "Stopped", playhead: 0, range: 0..<1, rate: 48_000, target: "Voice",
                                        lastEdit: nil, warnings: [later, other, fault], inputFaults: speech.recordingFaults)
        #expect(status.recordingMessages == [later, other, fault])
        speech.beginRecording()
        speech.inputWarnings([later])
        #expect(spoken.last == later)
    }

    @Test func detailedFrameAnnouncementsDoNotReadThePositionTwice() {
        defer { defaults.removePersistentDomain(forName: suite) }
        var spoken = [String]()
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }) { text, _ in spoken.append(text) }
        defaults.set(true, forKey: EditorSpeech.Policy.detailed)
        defaults.set(true, forKey: "announceTimes")
        defaults.set("frames", forKey: "spokenTimeUnits")
        speech.didMark(start: true, frame: 41, rate: 48_000)
        #expect(spoken == ["Selection start, 41 frames"])
    }

    @Test func nonmodalWarningsKeepEditorFocusAndSupportKeyboardReview() async throws {
        defer { defaults.removePersistentDomain(forName: suite) }
        // A four-note FM phrase leaves visible transients and spaces at
        // the selection edges, including at the minimum window width.
        let pitch = [196.0, 246.94, 293.66, 392.0]
        let notes = (0..<8_000).map { frame -> Float in
            let time = Double(frame % 2_000) / 8_000
            let phase = 2 * Double.pi * time * pitch[frame / 2_000]
            let gain = min(1, time * 80) * exp(-8 * time) * min(1, (0.25 - time) * 40)
            return Float(gain * sin(phase + 1.5 * sin(phase * 2)) * 0.72)
        }
        let clip = try AudioClip(samples: [notes], sampleRate: 8_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let sound = EditorSession(clip: clip, displayName: "audit-demo.wav", speech: speech, defaults: defaults)
        let project = TimelineSession(speech: speech.forAnotherEditor(), defaults: defaults)
        defer { sound.close(); project.close() }
        project.load(LayeredSound.project(from: clip, name: "Melody", defaults: defaults))
        sound.select(1_000..<3_000)
        func inspect(_ content: some View, _ scope: String, notices: EditorNotices, warn: () -> Void) async throws {
            let view = content.defaultAppStorage(defaults).shortcutScope(scope)
            let window = NSWindow(contentViewController: ShortcutSurface.hosting(view, sizing: []))
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.setContentSize(NSSize(width: 420, height: 320))
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
            let responder = window.firstResponder
            warn()
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
            let shortcuts = InterfaceShortcuts()
            func action(_ id: String) throws -> InterfaceShortcuts.Action {
                let target = ShortcutTarget(kind: "control", context: scope, name: "editorNotice." + id, action: "Activate")
                #expect(WaveformShortcutCatalogue.targets.contains(target))
                return try #require(shortcuts.controls(in: window).first { $0.target == target })
            }
            #expect(window.firstResponder === responder && window.attachedSheet == nil)
            let name = "editor-warning-" + scope.lowercased()
            try captureQualityWindow(window, name: name, appearance: .aqua)
            #expect(try action("details").perform())
            await Task.yield()
            try captureQualityWindow(window, name: name + "-open", appearance: .aqua)
            window.setContentSize(NSSize(width: 930, height: 520))
            try captureQualityWindow(window, name: name + "-dark", appearance: .darkAqua)
            #expect(try action("dismiss").perform())
            #expect(notices.messages.isEmpty && window.attachedSheet == nil)
        }
        try await inspect(EditorView(session: sound), "Waveform", notices: sound.notices) {
            sound.playbackError = "The audio output stopped. Check the output device and play again."
        }
        try await inspect(AUdit.TimelineView(session: project), "Multitrack", notices: project.notices) {
            project.errorMessage = "Unlock the selected tracks before trimming."
        }
    }
}
