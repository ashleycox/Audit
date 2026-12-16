import AppKit
import Testing
@testable import AUdit

@MainActor struct ChangeVolumeSheetTests {
    @Test func openingDuringPlaybackThenCancellingOrApplyingPreservesTheSelection() async throws {
        let preferences = UserDefaults.standard
        let settingsKey = "effect.last." + WaveEffect.gain.rawValue
        // The sheet reads its most recent effect settings from the standard preference domain. Restore the
        // previous value so the fixture's half-gain setting stays local to this test.
        let originalSettings = preferences.object(forKey: settingsKey)
        preferences.set(["value": 20 * log10(0.5)], forKey: settingsKey)
        defer {
            if let originalSettings { preferences.set(originalSettings, forKey: settingsKey) }
            else { preferences.removeObject(forKey: settingsKey) }
        }

        let samples = [Float](repeating: 0.00001, count: 48_000)
        let sound = try AudioClip(samples: [samples], sampleRate: 48_000)
        let playback = SilentPlayback()
        let editor = EditorSession(clip: sound, displayName: "Change Volume", audio: playback)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 420),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
            editor.close()
        }
        let selected = 12_000..<36_000
        editor.select(selected)
        // Opening controls leaves the original playing. Only starting
        // a preview should take over the transport.
        editor.play(rate: 1, from: selected.lowerBound)
        try #require(playback.isRunning)

        EffectWindows.show(.basic(.gain), editor: editor, in: window)
        let firstSheet = try #require(window.attachedSheet)
        #expect(firstSheet.title == "Change Volume")
        #expect(editor.transportLabel == "Playing" && playback.isRunning)
        EffectWindows.show(.basic(.gain), editor: editor, in: window)
        #expect(window.sheets.count == 1)
        try press(53, "\u{1B}", in: firstSheet)
        try await waitForDismissal(from: window, editor: editor)
        #expect(editor.waveformRevision == 0)
        #expect(editor.selection == selected)

        let undo = UndoManager()
        undo.groupsByEvent = false
        editor.undoManager = undo
        undo.beginUndoGrouping()
        EffectWindows.show(.basic(.gain), editor: editor, in: window)
        try press(36, "\r", in: #require(window.attachedSheet))
        try await waitForDismissal(from: window, editor: editor)
        undo.endUndoGrouping()
        #expect(editor.selection == selected)
        #expect(editor.clip.interleaved(0..<selected.lowerBound) == sound.interleaved(0..<selected.lowerBound))
        #expect(editor.clip.interleaved(selected.upperBound..<sound.frameCount) == sound.interleaved(selected.upperBound..<sound.frameCount))
        #expect(editor.clip.interleaved(selected).allSatisfy { abs($0 - Double(samples[0]) / 2) < 1e-12 })
        #expect(undo.canUndo)
        undo.undo()
        #expect(editor.clip.interleaved(selected) == sound.interleaved(selected))
    }

    @Test func namedCurvePresetAppliesThroughTheSheetAndEmptyDocumentsDeclineIt() async throws {
        let keys = ["effect.presets.Shape Volume", "effect.last.Shape Volume"]
        let defaults = UserDefaults.standard, previous = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        var curve: [String: Double] = [:]
        EffectEnvelope.volume.write([EnvelopePoint(0, 0), EnvelopePoint(25, -6), EnvelopePoint(75, -6), EnvelopePoint(100, 0)], to: &curve)
        defaults.set(["Four point dip": curve], forKey: keys[0])
        let clip = try AudioClip(samples: [[1, 1, 1, 1, 1]], sampleRate: 48_000)
        let editor = EditorSession(clip: clip, displayName: "Curve")
        let empty = EditorSession(clip: .empty, displayName: "Empty")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
            editor.close()
            empty.close()
        }
        EffectWindows.show(.catalog(.shapeVolume), editor: empty, in: window, presetName: "Four point dip")
        #expect(window.attachedSheet == nil)
        editor.select(0..<5)
        EffectWindows.show(.catalog(.shapeVolume), editor: editor, in: window, presetName: "Four point dip")
        try press(36, "\r", in: #require(window.attachedSheet))
        try await waitForDismissal(from: window, editor: editor)
        let values = editor.clip.interleaved(0..<5)
        #expect(values[0] == 1 && values[4] == 1)
        #expect(values[1...3].allSatisfy { abs($0 - pow(10, -6.0 / 20)) < 1e-12 })
    }

    @Test(.timeLimit(.minutes(1))) func aCancelledPreviewCannotOverwriteItsReplacement() async throws {
        let source = try AudioClip.silence(frames: 16, sampleRate: 8000, channels: 1)
        let editor = EditorSession(clip: source, displayName: "Preview")
        let player = EffectAudition(player: SilentPlayback())
        defer { player.stop(); editor.close() }
        editor.select(0..<16)
        // Replacing a task before it starts would exercise only the
        // early cancellation check. Wait until the first renderer is
        // actually running. Cancellation ends its AsyncStream iteration.
        let started = AsyncStream<Void>.makeStream()
        let pending = AsyncStream<Void>.makeStream()
        defer {
            started.continuation.finish()
            pending.continuation.finish()
        }
        player.play(.processed, editor: editor, needsFullSelection: true) { _ in
            started.continuation.yield()
            for await _ in pending.stream {}
            throw AudioEditError.invalidParameter
        }
        var starts = started.stream.makeAsyncIterator()
        try #require(await starts.next() != nil)
        player.play(.processed, editor: editor, needsFullSelection: true, refreshing: true) { _ in
            throw AudioEditError.invalidRange
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while player.mode != nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(player.error == AudioEditError.invalidRange.localizedDescription)
        #expect(editor.waveformRevision == 0 && editor.selection == 0..<16)
    }

    private func press(_ keyCode: UInt16, _ characters: String, in sheet: NSWindow) throws {
        sheet.contentView?.layoutSubtreeIfNeeded()
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber,
                                                  context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                                  isARepeat: false, keyCode: keyCode))
        #expect(sheet.performKeyEquivalent(with: event))
    }

    private func waitForDismissal(from window: NSWindow, editor: EditorSession) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while (window.attachedSheet != nil || editor.isBusy) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(window.attachedSheet == nil && !editor.isBusy)
    }
}
