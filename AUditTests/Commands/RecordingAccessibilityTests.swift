import AppKit
import AVFAudio
import CoreAudio
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct RecordingAccessibilityTests {
    @Test func countInAndPreRollFollowTheAudibleCueAndPunch() throws {
        let times = try RecordingCueTimes(now: 1_000_000_000, duration: 3, cueLatency: 0.2, backingLatency: 0.1)
        // The host timestamps distinguish when the cue is scheduled from when it becomes audible.
        // Announcement phases advance from audible start to punch.
        let schedule = RecordingLeadIn.Schedule(audibleStart: times.audible, punch: times.punch, beats: 4, bpm: 120)
        #expect(schedule.phase(at: times.cue) == .preparing)
        #expect(schedule.phase(at: times.audible) == .countIn(4))
        #expect(schedule.phase(at: times.audible + AVAudioTime.hostTime(forSeconds: 0.75)) == .countIn(3))
        #expect(schedule.phase(at: times.audible + AVAudioTime.hostTime(forSeconds: 2.25)) == .preRoll(1))
        #expect(schedule.phase(at: times.punch) == .awaitingInput)
    }

    @Test func signalWarningsKeepEachChannelsFirstAcceptedFrameAcrossBlocks() throws {
        let left = RecordingSignalWarnings(channel: 1, threshold: 0.001, quietFrames: 4, dropoutFrames: 2...3)
        let right = RecordingSignalWarnings(channel: 2, threshold: 0.001, quietFrames: 4, dropoutFrames: 2...3)
        let first: [Float] = [0, 0, 0.2, 0, 0, -1, 0, 0, 0]
        try first.withUnsafeBufferPointer { buffer in
            let samples = try #require(buffer.baseAddress)
            left.measure(samples, frames: 3, stride: 3, at: 100)
            right.measure(samples, frames: 3, stride: 3, at: 100)
        }
        let second: [Float] = [0, 0, 0.2]
        try second.withUnsafeBufferPointer { buffer in
            let samples = try #require(buffer.baseAddress)
            left.measure(samples, frames: 1, stride: 3, at: 103)
            right.measure(samples, frames: 1, stride: 3, at: 103)
        }
        let leftEntries = left.drain(), rightEntries = right.drain()
        #expect(leftEntries.map(\.0) == [.quiet] && leftEntries.map(\.1) == [100])
        #expect(rightEntries.map(\.0) == [.fullScale] && rightEntries.map(\.1) == [101])
        #expect(right.drain().isEmpty)
    }

    @Test func digitalDropoutWaitsForSignalToReturnAcrossBlocks() throws {
        let signal = RecordingSignalWarnings(channel: 0, threshold: 0.001,
                                             quietFrames: 20, dropoutFrames: 2...3)
        let data: [Float] = [0.2, 0, 0, 0.3]
        try data.withUnsafeBufferPointer { buffer in
            let samples = try #require(buffer.baseAddress)
            signal.measure(samples, frames: 3, stride: 1, at: 100)
            #expect(signal.drain().isEmpty)
            signal.measure(samples.advanced(by: 3), frames: 1, stride: 1, at: 103)
        }
        let event = try #require(signal.drain().first)
        #expect(event.0 == .dropout && event.1 == 101)
    }

    @Test func warningReviewMapsFromRawRateAndRejectsTrimmedFrames() throws {
        let warning = RecordingHistory.Entry(kind: .warning, range: 240..<241, text: "Full-scale input", source: "Interview · Channel 1", channelRange: 1..<2)
        #expect(RecordingWarningReview.position(for: warning, origin: 1_000, advance: 20, in: 1_000..<1_200,
                                               sourceRate: 48_000, destinationRate: 24_000) == 1_100)
        #expect(RecordingWarningReview.position(for: warning, origin: 1_000, advance: 140, in: 1_000..<1_200,
                                               sourceRate: 48_000, destinationRate: 24_000) == nil)
    }

    @Test func recordingWarningsAndPlaybackOutputRenderInBothAppearances() throws {
        let warning = RecordingHistory.Entry(kind: .warning, range: 240..<241, text: "Input reached full scale", source: "Interview microphone · Channel 2", channelRange: 1..<2)
        let review = try #require(RecordingWarningReview(history: .init(sampleRate: 48_000, entries: [warning])) { _ in 240 })
        let controls = NSWindow(contentViewController: ShortcutSurface.hosting(PlaybackOutputControls()))
        let warningSheet = RecordingWarningReviewSheet(review: review, canGo: true, dismiss: {}, go: { _ in })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        let sheet = NSWindow(contentViewController: ShortcutSurface.hosting(warningSheet))
        let cues = NSWindow(contentViewController: ShortcutSurface.hosting(VStack(alignment: .leading, spacing: 8) {
            RecordingLeadInView(schedule: .init(audibleStart: AudioGetCurrentHostTime(), punch: AudioGetCurrentHostTime() + AVAudioTime.hostTime(forSeconds: 30), beats: 8, bpm: 120))
            RecordingInputPeakView(peak: 0.7)
            RecordingInputWarningsView(warnings: ["Interview microphone · Channel 2: Input reached full scale", "Room microphone · Channel 1: Possible digital dropout"])
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))))
        for window in [controls, sheet, cues] { window.isReleasedWhenClosed = false }
        defer { controls.close(); sheet.close(); cues.close() }
        controls.setContentSize(.init(width: 480, height: 398))
        sheet.setContentSize(.init(width: 440, height: 300))
        cues.setContentSize(.init(width: 320, height: 176))
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            try captureQualityWindow(controls, name: "a11y-output-\(appearance.rawValue)", appearance: appearance)
            try captureQualityWindow(sheet, name: "a11y-take-warnings-\(appearance.rawValue)", appearance: appearance)
            try captureQualityWindow(cues, name: "a11y-recording-indicators-\(appearance.rawValue)", appearance: appearance)
        }
    }
}

extension RecordingAccessibilityTests {
    @Test func linkedMetersInheritSourceSettingsWithoutLosingIndependentValues() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("truePeak", forKey: "meterStyle")
        defaults.set("rms", forKey: MeterProfile.Signal.input.key("meterStyle"))
        defaults.set(300, forKey: MeterProfile.Signal.input.key("meterAverageMS"))
        defaults.set(true, forKey: MeterProfile.Signal.input.key("linked"))
        #expect(MeterProfile(.input, defaults).style == .truePeak)
        defaults.set(false, forKey: MeterProfile.Signal.input.key("linked"))
        #expect(MeterProfile(.input, defaults).style == .rms)
        #expect(MeterProfile(.input, defaults).averageMS == 300)
        #expect(MeterProfile(.master, defaults).style == .peak)
        let form = Form { MeterProfileSettings(showsExample: true) }.formStyle(.grouped).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(form))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        for (appearance, width) in [(NSAppearance.Name.aqua, 600), (.darkAqua, 490)] {
            window.setContentSize(.init(width: width, height: 580))
            try captureQualityWindow(window, name: "settings-meters-\(appearance.rawValue)", appearance: appearance)
        }
    }
}
