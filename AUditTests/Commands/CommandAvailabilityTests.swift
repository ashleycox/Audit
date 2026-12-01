import AppKit
import Testing
@testable import AUdit

@MainActor struct CommandAvailabilityTests {
    @Test func draggingBackwardsWithTheSecondaryButtonLeavesTheEditSelectionIntact() throws {
        let clip = try AudioClip.silence(frames: 1000, sampleRate: 1000, channels: 1)
        let editor = EditorSession(clip: clip, displayName: "Pointer range")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 100), styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = WaveformInput(frame: window.contentLayoutRect)
        window.contentView = view
        view.session = editor
        defer { window.close(); editor.close() }
        func mouse(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 50), modifierFlags: [.control],
                                            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        editor.select(10..<20)
        #expect(!editor.canPerform(.zoomPointerRange))
        // Drag the pointer range backwards with a separate edit selection already present. The preview bounds
        // should normalize to increasing frames while the edit brackets stay put.
        view.rightMouseDown(with: try mouse(.rightMouseDown, x: 400))
        view.rightMouseDragged(with: try mouse(.rightMouseDragged, x: 125))
        let menu = try #require(view.menuAfterSecondaryClick(at: 125))
        let zoom = try #require(menu.item(withTitle: EditorCommand.zoomPointerRange.title))
        #expect(editor.canPerform(.playPointerRange) && view.validateMenuItem(zoom))
        menu.performActionForItem(at: menu.index(of: zoom))
        #expect(editor.visibleRange == 250..<800 && editor.selection == 10..<20)
        editor.perform(.deleteSelection)
        #expect(!editor.canPerform(.zoomPointerRange) && !editor.canPerform(.playPointerRange))
    }

    @Test func waveformRejectsProjectEditsThroughShortcuts() throws {
        let clip = try AudioClip(samples: [[0.1, 0.2, 0.3]], sampleRate: 48_000)
        let editor = EditorSession(clip: clip, displayName: "Wave")
        editor.select(1..<3)
        defer { editor.close() }
        for command in [EditorCommand.cutAllTracks, .deleteAllTracks, .previewCutAllTracks] {
            #expect(!editor.canPerform(command))
            editor.perform(command)
            #expect(editor.clip.frameCount == 3 && editor.selection == 1..<3)
        }
    }

    @Test func clipboardAndBoundaryActionsUseTheSameStateInTheMenuAndWaveform() throws {
        let clip = try AudioClip.silence(frames: 100, sampleRate: 48_000, channels: 1)
        let editor = EditorSession(clip: clip, displayName: "Wave")
        let previous = EditorSession.clipboard
        defer { EditorSession.clipboard = previous; editor.close() }
        EditorSession.clipboard = nil
        for command in [EditorCommand.paste, .pasteFileStart, .pasteFileEnd, .pasteFinish, .pasteNew, .replaceClipboard, .mixClipboard, .overwriteClipboard, .crossfadeClipboard] {
            #expect(!editor.canPerform(command))
        }
        #expect(!editor.canPerform(.recallSelection))
        #expect(!editor.canPerform(.toggleRight))
        #expect(!editor.canPerform(.playFromFinish))
        EditorSession.clipboard = clip
        editor.select(10..<10)
        #expect(editor.canPerform(.paste))
        #expect(editor.canPerform(.playFromFinish))
        #expect(!editor.canPerform(.cut))
        #expect(!editor.canPerform(.crossfadeClipboard))
        let input = WaveformInput()
        input.session = editor
        let pointer = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero,
                                                      modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                      context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        let cut = try #require(input.menu(for: pointer)?.item(withTitle: EditorCommand.cut.title))
        #expect(!input.validateMenuItem(cut))
        #expect(input.accessibilityCustomActions()?.contains { $0.name == EditorCommand.playSelection.title } == false)
        editor.select(10..<20)
        #expect(editor.canPerform(.crossfadeClipboard))
        #expect(input.validateMenuItem(cut))
        #expect(input.accessibilityCustomActions()?.contains { $0.name == EditorCommand.playSelection.title } == true)
    }

    @Test func lockedProjectTracksDisableOnlyAffectedDestructiveEdits() throws {
        let clip = try AudioClip.silence(frames: 100, sampleRate: 48_000, channels: 1)
        let asset = UUID()
        let region = TimelineRegion(asset: asset, name: "Speech", start: 0, source: 0..<100)
        let speech = TimelineTrack(name: "Speech", regions: [region])
        var music = TimelineTrack(name: "Music")
        music.locked = true
        let timeline = TimelineSession()
        timeline.load(TimelineProject(tracks: [speech, music], assets: [asset: clip]))
        defer { timeline.close() }
        timeline.selectedTracks = [speech.id, music.id]
        #expect(!timeline.canPerform(.cutAllTracks))
        #expect(!timeline.canPerform(.deleteAllTracks))
        #expect(!timeline.canPerform(.trim))
        #expect(timeline.canPerform(.copy))
        timeline.selectedTracks = [speech.id]
        #expect(!timeline.canSplitAtPlayhead)
        timeline.splitAtPlayhead()
        #expect(timeline.project.tracks[0].regions.count == 1)
        timeline.seek(50)
        #expect(timeline.canSplitAtPlayhead)
        timeline.splitAtPlayhead()
        #expect(timeline.project.tracks[0].regions.count == 2)
        #expect(!timeline.canSplitAtPlayhead)
    }

    @Test func projectInputCheckEnablesTheLevelCommandWhenTheSelectedTrackHasALevel() throws {
        let track = TimelineTrack(name: "Input")
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let timeline = TimelineSession(speech: speech, defaults: defaults)
        timeline.load(TimelineProject(tracks: [track]))
        timeline.selectTrack(track.id)
        timeline.checkingInputs = true
        defer { timeline.checkingInputs = false; timeline.close() }

        #expect(!timeline.canPerform(.readLevels) && !timeline.perform(.readLevels))
        timeline.trackLevels = [track.id: 0.5]
        #expect(timeline.canPerform(.readLevels) && timeline.perform(.readLevels))
    }
}

@MainActor struct BusyWaveformTests {
    @Test func cancelPreservesSelectionAndMakesCommandsAvailableAgain() async throws {
        let clip = try AudioClip(samples: [[0.25, 0.5]], sampleRate: 48_000)
        let editor = EditorSession(clip: clip, displayName: "Cancel effect")
        defer { editor.close() }
        editor.process(name: "Slow effect") { sound in
            try await Task.sleep(for: .seconds(30))
            return sound
        }
        #expect(editor.isBusy && !editor.canPerform(.changeVolume))
        #expect(editor.canPerform(.readPosition) && editor.canPerform(.cancelProcessing))
        editor.perform(.cancelProcessing)
        for _ in 0..<100 where editor.isBusy { try await Task.sleep(for: .milliseconds(4)) }
        #expect(!editor.isBusy && editor.canPerform(.changeVolume))
        #expect(editor.clip.interleaved(0..<2) == [0.25, 0.5])
        #expect(editor.selection == 0..<2)
    }
}
