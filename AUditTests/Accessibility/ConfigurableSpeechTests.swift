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
