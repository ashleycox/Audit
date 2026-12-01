import AppKit
import Testing
@testable import AUdit

@MainActor struct TimeSeekTests {
    @Test func fixedIntervalsUseDocumentTimeAndPreserveBothEditorsSelections() throws {
        // Use an unusual rate and different zoom widths in the two editors. A fixed time seek must still
        // follow the sample rate independently of the viewport or selection size.
        let rate = 1001.0, end = 8_000_000
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let silent = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: try .silence(frames: end, sampleRate: rate, channels: 1), displayName: "Time seeks",
                                   speech: silent, defaults: defaults)
        let timeline = TimelineSession(speech: silent)
        timeline.load(TimelineProject(sampleRate: rate, tracks: [TimelineTrack(name: "Track", retainedEnd: end)]))
        defer { editor.close(); timeline.close() }
        editor.zoom(length: 23)
        timeline.zoom(29)
        let selection = 10..<20
        editor.select(selection)
        timeline.selection = selection
        let start = end / 2
        for (interval, step) in zip(TimeSeek.intervals, [100, 1001, 10_010, 60_060, 600_600, 3_603_600]) {
            editor.seek(to: start)
            timeline.seek(start)
            editor.perform(interval.forward)
            #expect(timeline.perform(interval.forward))
            #expect(editor.position == start + step && timeline.position == start + step)
            editor.perform(interval.backward)
            #expect(timeline.perform(interval.backward))
            #expect(editor.position == start && timeline.position == start)
            #expect(editor.selection == selection && timeline.selection == selection)
        }
    }

    @Test func repeatedAssignedKeyClampsAtEachBoundaryAndRejectsAnEmptySound() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        try store.assign(.init("b"), to: .seekBackwardOneSecond)
        try store.assign(.init("v"), to: .seekForwardOneSecond)
        let silent = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: try .silence(frames: 1500, sampleRate: 1000, channels: 1), displayName: "Seek keys", speech: silent, defaults: defaults)
        let empty = EditorSession(clip: .empty, displayName: "Empty", speech: silent, defaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320), styleMask: [], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = WaveformInput(frame: window.contentLayoutRect)
        view.shortcuts = store
        view.session = editor
        window.contentView = view
        defer { editor.close(); empty.close(); window.close() }
        try #require(window.makeFirstResponder(view))
        func press(_ key: String, code: UInt16, repeatKey: Bool = false) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: repeatKey, keyCode: code))
            view.keyDown(with: event)
        }
        try press("v", code: 9)
        #expect(editor.position == 1000)
        try press("v", code: 9, repeatKey: true)
        #expect(editor.position == 1500)
        try press("b", code: 11)
        try press("b", code: 11, repeatKey: true)
        #expect(editor.position == 0)
        view.session = empty
        #expect(!empty.canPerform(.seekForwardOneSecond))
        try press("v", code: 9)
        #expect(empty.position == 0)
        #expect(!window.isVisible)
    }

    @Test func seekToEndDuringPendingPlaybackPausesAtTheBoundary() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let timeline = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }))
        timeline.load(TimelineProject(tracks: [TimelineTrack(name: "Audio", retainedEnd: 96_000)]))
        defer { timeline.close() }
        timeline.play(1, from: 48_000)
        #expect(timeline.status == "Preparing playback")
        #expect(timeline.perform(.seekForwardOneSecond))
        #expect(timeline.status == "Paused" && timeline.position == 96_000 && timeline.playbackRequest == nil)
    }

    @Test func timeSeeksInsideAndOutsidePlaySelectionRespectTheOriginalAudition() throws {
        let playback = SilentPlayback()
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: try .silence(frames: 10_000, sampleRate: 1000, channels: 1), displayName: "Audition",
                                   speech: speech, defaults: defaults, audio: playback)
        let timeline = TimelineSession(speech: speech)
        timeline.load(TimelineProject(sampleRate: 1000, tracks: [TimelineTrack(name: "Track", retainedEnd: 10_000)]))
        defer { editor.close(); timeline.close() }
        let selected = 1000..<3200
        editor.select(selected)
        timeline.selection = selected
        for command in [EditorCommand.playSelection, .seekForwardOneSecond, .seekBackwardOneSecond] {
            editor.perform(command)
            #expect(timeline.perform(command))
            #expect(playback.isRunning && playback.finish == 3200)
            #expect(timeline.status == "Preparing playback" && timeline.auditionSpan?.finish == 3200)
        }
        #expect(editor.position == 1000 && timeline.position == 1000)
        editor.perform(.seekBackwardTenthSecond)
        #expect(timeline.perform(.seekBackwardTenthSecond))
        #expect(!playback.isRunning && editor.transportLabel == "Paused" && editor.position == 900)
        #expect(timeline.playbackRequest == nil && timeline.status == "Paused" && timeline.position == 900)
        #expect(editor.selection == selected && timeline.selection == selected)
    }

    @Test func seekingWithinRepeatedAndDisjointWaveformRangesKeepsTheCurrentPassAndLoopPoint() throws {
        let playback = SilentPlayback()
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let editor = EditorSession(clip: try .silence(frames: 500, sampleRate: 100, channels: 1), displayName: "Loop",
                                   speech: speech, defaults: defaults, audio: playback)
        defer { editor.close() }
        let passes = try PlaybackSequence([0..<50, 100..<130, 100..<130])
        editor.play(rate: 1, from: 0, until: 130, sequence: passes)
        playback.elapsedFrames = 85
        editor.perform(.seekForwardTenthSecond)
        #expect(editor.position == 115 && playback.sequence?.streamLength == 15)
        let loop = try PlaybackSequence([0..<50, 100..<130], repeatBeginningAt: 50)
        editor.play(rate: 1, from: 0, until: 130, sequence: loop)
        playback.elapsedFrames = 85
        editor.perform(.seekForwardTenthSecond)
        #expect(playback.sequence?.segment(at: 0) == 115..<130)
        #expect(playback.sequence?.segment(at: 15) == 100..<130)
        editor.seek(to: 75)
        #expect(editor.transportLabel == "Paused" && editor.position == 75 && !playback.isRunning)
    }
}
