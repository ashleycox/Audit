import AppKit
import Testing
@testable import AUdit

@MainActor struct SelectionNudgeTests {
    private let domain = UUID().uuidString
    private let defaults: UserDefaults

    init() throws { defaults = try #require(UserDefaults(suiteName: domain)) }

    @Test func factoryIntervalsRoundToFramesAndRetainStoredCustomPercent() {
        defer { defaults.removePersistentDomain(forName: domain) }
        let distance = NavigationDistance.fineEdge
        #expect(distance.frames(visible: 8, rate: 48_000, defaults: defaults) == 480)
        // Convert factory times at 48 kHz, including the shortest value that needs rounding. Switching to a
        // percentage and back should preserve both independently stored settings.
        for (interval, frames) in zip(NudgeInterval.allCases, [5, 480, 4_800, 48_000, 480_000, 2_880_000]) {
            defaults.set(interval.rawValue, forKey: distance.key(.interval))
            #expect(distance.frames(visible: 8, rate: 48_000, defaults: defaults) == frames)
        }
        defaults.set(3.5, forKey: distance.key(.percent))
        #expect(distance.frames(visible: 2_000, rate: 48_000, defaults: defaults) == 70)
        defaults.set(NavigationUnit.interval.rawValue, forKey: distance.unitKey)
        #expect(distance.frames(visible: 8, rate: 48_000, defaults: defaults) == 2_880_000)
    }

    @Test func bracketChordsNudgeEitherEdgeThroughTheWaveformResponder() throws {
        defer { defaults.removePersistentDomain(forName: domain) }
        let waveform = WaveformInput(frame: .zero)
        let playback = SilentPlayback()
        let session = try waveformSession(playback: playback)
        defer { session.close() }
        defaults.set(NudgeInterval.tenthSecond.rawValue, forKey: NavigationDistance.fineEdge.key(.interval))
        session.seek(to: 1_250)
        session.select(1_000..<2_000)
        session.setVisibleRange(900..<2_500)
        session.perform(.pause)
        waveform.session = session
        waveform.shortcuts = ShortcutStore(defaults: defaults)
        let keys: [(UInt16, String, String, NSEvent.ModifierFlags, EditorCommand, Range<Int>)] = [
            (33, "[", "{", .shift, .nudgeStartEarlier, 900..<2_000),
            (33, "[", "”", [.shift, .option], .nudgeStartLater, 1_000..<2_000),
            (30, "]", "}", .shift, .nudgeFinishEarlier, 1_000..<1_900),
            (30, "]", "’", [.shift, .option], .nudgeFinishLater, 1_000..<2_000)
        ]
        for (code, key, glyph, modifiers, command, range) in keys {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: 0, windowNumber: 0, context: nil, characters: glyph, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: code))
            #expect(waveform.shortcuts.command(for: event) == command)
            waveform.keyDown(with: event)
            #expect(session.selection == range && session.position == 1_250)
            #expect(playback.isRunning)
            let expected = code == 33 ? 900..<1_000 : 1_900..<2_000
            #expect(playback.start..<playback.finish == expected)
        }
        session.perform(.pause)
        #expect(session.position == 1_250 && !playback.isRunning)
        #expect(waveform.shortcuts.command(for: ShortcutChord("i", [.shift, .option])) == .previewStart)
        #expect(waveform.shortcuts.command(for: ShortcutChord("o", [.shift, .option])) == .previewFinish)
    }

    @Test func stoppedNudgeChangesTheBracketSilently() throws {
        defer { defaults.removePersistentDomain(forName: domain) }
        let playback = SilentPlayback()
        let session = try waveformSession(playback: playback)
        defer { session.close() }
        session.select(100..<200)
        session.perform(.nudgeFinishLater)
        #expect(session.selection == 100..<210 && session.position == 0)
        #expect(session.transportLabel == "Stopped" && !playback.isRunning)
    }

    @Test func waveformContextMenuNudgesTheSelectionAndDisablesAClampedDirection() throws {
        defer { defaults.removePersistentDomain(forName: domain) }
        let session = try waveformSession(playback: SilentPlayback())
        defer { session.close() }
        let waveform = WaveformInput(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        waveform.session = session
        session.select(0..<200)
        let contextClick = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let menu = try #require(waveform.menu(for: contextClick)?.item(withTitle: "Adjust Selection")?.submenu)
        menu.update()
        let start = try #require(menu.items.first { $0.representedObject as? String == EditorCommand.nudgeStartEarlier.rawValue })
        let finish = try #require(menu.items.first { $0.representedObject as? String == EditorCommand.nudgeFinishLater.rawValue })
        #expect(!start.isEnabled && finish.isEnabled)
        menu.performActionForItem(at: menu.index(of: finish))
        #expect(session.selection == 0..<210)
    }

    @Test func largeNudgeAuditionsOnlyTheSecondNextToTheNewBracket() throws {
        defer { defaults.removePersistentDomain(forName: domain) }
        // Move the bracket sixty seconds at 1 kHz but expect only the final second to play. The audible range
        // is bounded independently of the edit distance.
        let result = try #require(SelectionNudge(command: .nudgeStartLater, selection: 0..<80_000,
                                                 distance: 60_000, duration: 80_000, rate: 1_000))
        #expect(result.selection == 60_000..<80_000)
        #expect(result.audition == 59_000..<60_000)
    }

    @Test func pausedProjectNudgesReplacePendingAuditionWithoutMovingThePlayhead() async throws {
        defer { defaults.removePersistentDomain(forName: domain) }
        let playback = SilentTimelinePlayback()
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults, transport: playback)
        defer { session.close() }
        let clip = try AudioClip(samples: [Array(repeating: 0.25, count: 8_000)], sampleRate: 8_000)
        let asset = UUID()
        let track = TimelineTrack(name: "Track", regions: [.init(asset: asset, name: "Clip", start: 0, source: 0..<8_000)])
        session.load(TimelineProject(sampleRate: 8_000, tracks: [track], assets: [asset: clip]))
        defaults.set(NudgeInterval.tenthSecond.rawValue, forKey: NavigationDistance.fineEdge.key(.interval))
        session.seek(3_000)
        session.selection = 2_000..<6_000
        session.perform(.pause)
        let lane = LaneResponder(session: session, track: track)
        let click = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let menu = try #require(lane.menu(for: click)?.item(withTitle: "Adjust Selection")?.submenu)
        let start = try #require(menu.item(withTitle: EditorCommand.nudgeStartEarlier.title))
        #expect(start.isEnabled)
        menu.performActionForItem(at: menu.index(of: start))
        #expect(session.selection == 1_200..<6_000)
        #expect(session.perform(.nudgeFinishEarlier))
        await session.playbackRequest?.value
        #expect(session.selection == 1_200..<5_200 && session.position == 3_000)
        #expect(playback.isRunning && playback.bounds == 5_200..<6_000)
        #expect(playback.samples[0].first != 0)
        session.perform(.pause)
        #expect(session.position == 3_000 && !playback.isRunning)
    }

    @Test func snapBothUsesTheReferenceChannelEvenWhenAutomaticSnappingIsOff() async throws {
        defer { defaults.removePersistentDomain(forName: domain) }
        var announcements: [String] = []
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }, post: { text, _ in announcements.append(text) })
        defaults.set(false, forKey: "snapMarkersToZero")
        defaults.set(2, forKey: "snapReference")
        defaults.set(2.0, forKey: "snapSearchMS")
        defaults.set("frames", forKey: "spokenTimeUnits")
        let samples: [Float] = [1, 1, -1, -1, -1, -1, 1, 1, 1, 1, -1, -1]
        let clip = try AudioClip(samples: [Array(repeating: 0.5, count: samples.count), samples], sampleRate: 1_000)
        let session = EditorSession(clip: clip, displayName: "Crossings", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { session.close() }
        session.seek(to: 7)
        session.select(3..<9)
        session.perform(.snapBothBracketsToZeroCrossings)
        await session.awaitRecordingEdit()
        #expect(session.selection == 2..<10 && session.position == 7)
        let announcement = try #require(announcements.last)
        #expect(announcement.contains("Selection start") && announcement.contains("2"))
        #expect(announcement.contains("Selection finish") && announcement.contains("10"))
    }

    @Test func oneShotSnapLeavesTheOppositeBracketAndReportsAMissingCrossing() async throws {
        defer { defaults.removePersistentDomain(forName: domain) }
        let samples: [Float] = [1, 1, -1, -1, -1, -1, -1, -1, -1, -1]
        let clip = try AudioClip(samples: [samples], sampleRate: 1_000)
        var announcements: [String] = []
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }, post: { text, _ in announcements.append(text) })
        defaults.set(2.0, forKey: "snapSearchMS")
        let session = EditorSession(clip: clip, displayName: "Crossings", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { session.close() }
        session.select(3..<7)
        session.perform(.snapStartToZeroCrossing)
        await session.awaitRecordingEdit()
        #expect(session.selection == 2..<7)
        session.perform(.snapFinishToZeroCrossing)
        await session.awaitRecordingEdit()
        #expect(session.selection == 2..<7)
        #expect(announcements.last == "No eligible zero crossing near selection finish")
    }

    @Test func snapBothFindsADistinctPairWhenBothBracketsFavourOneCrossing() async throws {
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(12.0, forKey: "snapSearchMS")
        let samples: [Float] = (0..<120).map { (90..<104).contains($0) ? -0.5 : 0.5 }
        let clip = try AudioClip(samples: [samples], sampleRate: 1_000)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = EditorSession(clip: clip, displayName: "Crossing pair", speech: speech, defaults: defaults, audio: SilentPlayback())
        defer { session.close() }
        session.select(100..<105)
        session.perform(.snapBothBracketsToZeroCrossings)
        await session.awaitRecordingEdit()
        #expect(session.selection == 90..<104)
    }

    private func waveformSession(playback: SilentPlayback) throws -> EditorSession {
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let clip = try AudioClip(samples: [Array(repeating: 0.25, count: 4_000)], sampleRate: 1_000)
        return EditorSession(clip: clip, displayName: "Nudge", speech: speech, defaults: defaults, audio: playback)
    }
}
