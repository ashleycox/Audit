import AppKit
import Testing
@testable import AUdit

struct TimelinePassageTests {
    private func project() throws -> TimelineProject {
        let values = [0.1234567890123, 0.25, 0.2345678901234, 0.5, 0.3456789012345, -0.125]
        let audio = try AudioClip(stored: values.withUnsafeBytes { Data($0) }, frames: 3, rate: 48_000, channels: 2)
        let asset = UUID()
        let first = TimelineTrack(name: "Voice", regions: [
            .init(asset: asset, name: "First", start: 0, source: 0..<3),
            .init(asset: asset, name: "Repeat", start: 3, source: 0..<3)
        ])
        let second = TimelineTrack(name: "Music", regions: [.init(asset: asset, name: "Music", start: 0, source: 0..<3)])
        return TimelineProject(tracks: [first, second], assets: [asset: audio])
    }

    @Test func normalisingRightKeepsLeftAndOtherOccurrencesOfSourceIntact() async throws {
        let project = try project(), track = project.tracks[0]
        let passage = TimelinePassage(project: project, trackIDs: [track.id], range: 0..<3, channel: .right)
        let applied = try await passage.applying(name: "Peak Normalise") { try AudioEffects.normalize($0, peakDB: 0) }
        let result = applied.project
        #expect(applied.selected == 0..<3)
        let newRegion = try #require(result.tracks[0].regions.first { $0.start == 0 })
        // Inspect the replacement media for the first occurrence and retain the original occurrence for
        // comparison. The left samples carry precision that a Float32 round trip would lose.
        let wet = try #require(result.assets[newRegion.asset])
        #expect(wet.interleaved(0..<3) == [0.1234567890123, 0.5, 0.2345678901234, 1, 0.3456789012345, -0.25])
        #expect(result.tracks[0].regions.contains(track.regions[1]))
        #expect(result.tracks[1].regions == project.tracks[1].regions)
        #expect(wet.frameCount == 3 && result.duration == 6)
    }

    @Test func fullMixPreviewKeepsUnselectedTracksAndOtherSideAudible() async throws {
        let project = try project()
        let target = TimelinePassage(project: project, trackIDs: [project.tracks[0].id], range: 0..<3, channel: .right)
        let solo = try await target.preview(inContext: false, original: false, name: "Invert") { try AudioEffects.invert($0) }
        let mix = try await target.preview(inContext: true, original: false, name: "Invert") { try AudioEffects.invert($0) }
        #expect(solo.samples(channel: 0, in: 0..<3) == [0, 0, 0])
        #expect(solo.samples(channel: 1, in: 0..<3) == [-0.25, -0.5, 0.125])
        #expect(mix.samples(channel: 1, in: 0..<3) == [0, 0, 0])
        #expect(mix.samples(channel: 0, in: 0..<3).allSatisfy { $0 > 0 })
    }

    @Test @MainActor func selectedTrackEffectsUndoTogetherAndLeaveSelectionIntact() async throws {
        let project = try project()
        let session = TimelineSession(speech: EditorSpeech(voiceOverEnabled: { false }))
        session.load(project)
        session.selectedTracks = Set(project.tracks.map(\.id))
        session.selection = 1..<3
        #expect(session.perform(.editLeftChannel))
        #expect(session.canPerform(.normalize))
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        undo.beginUndoGrouping()
        ProjectEffectTarget(session: session).apply(name: "Invert") { try AudioEffects.invert($0) }
        await session.operation?.value
        undo.endUndoGrouping()
        for track in session.project.tracks {
            let region = try #require(track.regions.first { $0.start == 1 })
            let audio = try #require(session.project.assets[region.asset])
            #expect(audio.interleaved(0..<2) == [-0.2345678901234, 0.5, -0.3456789012345, -0.125])
        }
        undo.undo()
        #expect(session.project.tracks.map(\.regions) == project.tracks.map(\.regions))
        #expect(session.selection == 1..<3 && session.passageChannel == .left && !undo.canUndo)
    }

    @Test @MainActor func copyNoiseProfileReadsOnlyTargetSide() async throws {
        let old = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: old) }
        let session = TimelineSession(speech: EditorSpeech(voiceOverEnabled: { false }))
        session.load(try project())
        session.selection = 1..<3
        #expect(session.perform(.editRightChannel))
        #expect(session.perform(.copyNoiseProfile))
        await session.operation?.value
        #expect(EditorSession.clipboard?.interleaved(0..<2) == [0.5, -0.125])
    }
    @Test @MainActor func projectNormaliseSheetAppliesOnlyToMarkedSide() async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(["value": 0], forKey: "effect.last.Peak Normalise")
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }))
        session.load(try project())
        session.selection = 0..<3
        #expect(session.perform(.editRightChannel))
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 720, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { if let sheet = window.attachedSheet { window.endSheet(sheet) }; window.close() }
        #expect(session.performPassageCommand(.normalize, in: window, defaults: defaults))
        await session.operation?.value
        let sheet = try #require(window.attachedSheet)
        sheet.contentView?.layoutSubtreeIfNeeded()
        let enter = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                   timestamp: 0, windowNumber: sheet.windowNumber, context: nil,
                                                   characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(sheet.performKeyEquivalent(with: enter))
        await session.operation?.value
        let replacement = try #require(session.project.tracks[0].regions.first { $0.start == 0 })
        #expect(session.project.assets[replacement.asset]?.interleaved(0..<3) == [0.1234567890123, 0.5, 0.2345678901234, 1, 0.3456789012345, -0.25])
    }

    @Test @MainActor func projectChannelCopyAndSilenceUseTheSameFrameRange() async throws {
        let previous = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: previous) }
        let session = TimelineSession(speech: EditorSpeech(voiceOverEnabled: { false }))
        session.load(try project())
        session.selection = 1..<3
        #expect(session.perform(.editRightChannel))
        #expect(session.perform(.copy))
        await session.operation?.value
        #expect(EditorSession.clipboard?.interleaved(0..<2) == [0.5, -0.125])
        #expect(AudioClipboard.shared.reference.timeline?.media.values.first?.interleaved(0..<2) == [0.5, -0.125])
        #expect(session.perform(.mute))
        await session.operation?.value
        let replacement = try #require(session.project.tracks[0].regions.first { $0.start == 1 })
        #expect(session.project.assets[replacement.asset]?.interleaved(0..<2) == [0.2345678901234, 0, 0.3456789012345, 0])
        #expect(session.selection == 1..<3)
    }

    @Test @MainActor func censorToneUsesTheRoomToneCopiedFromOneTrack() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        let previous = AudioClipboard.shared.reference
        defer {
            defaults.removePersistentDomain(forName: domain)
            AudioClipboard.shared.replace(with: previous)
        }
        defaults.set("preset.Overwrite with clipboard", forKey: "effect.start.Censor Tone")
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let session = TimelineSession(speech: speech, defaults: defaults)
        let original = try project()
        session.load(original)
        session.selectedTracks = [original.tracks[0].id]
        EditorSession.clipboard = try .silence(frames: 1, sampleRate: session.rate, channels: 2)
        session.selection = 2..<3
        #expect(session.perform(.copy))
        session.selection = 0..<3

        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 720, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { if let sheet = window.attachedSheet { window.endSheet(sheet) }; window.close(); session.close() }
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        #expect(session.performPassageCommand(.processorCensor, in: window, defaults: defaults))
        await session.operation?.value
        let sheet = try #require(window.attachedSheet)
        sheet.contentView?.layoutSubtreeIfNeeded()
        let enter = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                 timestamp: 0, windowNumber: sheet.windowNumber, context: nil,
                                                 characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        undo.beginUndoGrouping()
        #expect(sheet.performKeyEquivalent(with: enter))
        await session.operation?.value
        undo.endUndoGrouping()
        let edited = try #require(session.project.tracks[0].regions.first { $0.start == 0 })
        let audio = try #require(session.project.assets[edited.asset])
        #expect(audio.interleaved(0..<3) == [0.1234567890123, 0.25, 0.3456789012345, -0.125, 0.3456789012345, -0.125])
        #expect(session.duration == original.duration && session.selection == 0..<3)
        #expect(session.project.tracks[1].regions == original.tracks[1].regions)
        undo.undo()
        #expect(session.project.tracks[0].regions == original.tracks[0].regions && !undo.canUndo)
    }

    @Test @MainActor func cuttingAFadeCopiesTheOriginalDryTrackWithItsGaps() async throws {
        let previous = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: previous) }
        let asset = UUID()
        let audio = try AudioClip(samples: [[1, 1, 1]], sampleRate: 48_000)
        let region = TimelineRegion(asset: asset, name: "Voice", start: 1, source: 0..<3, fadeIn: 3)
        let track = TimelineTrack(name: "Voice", regions: [region], retainedEnd: 5, gainDB: -6)
        let session = TimelineSession(speech: EditorSpeech(voiceOverEnabled: { false }, post: { _, _ in }))
        session.load(TimelineProject(tracks: [track], assets: [asset: audio]))
        #expect(session.perform(.cut))
        await AudioClipboard.shared.reference.preparation?.value
        let sound = try #require(EditorSession.clipboard)
        #expect(sound.channelCount == 1 && sound.interleaved(0..<5) == [0, 0, 0.5, 1, 0])
        #expect(AudioClipboard.shared.reference.timeline?.tracks.first == [region])
        #expect(session.project.tracks[0].regions.isEmpty)
    }

    @Test @MainActor func copyingSeveralTracksClearsAnEarlierEffectReference() throws {
        // Save the process-wide clipboard before the test. Copying one track creates a usable effect
        // reference, while a subsequent multi-track copy must clear the previous reference.
        let previous = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: previous) }
        let session = TimelineSession(speech: EditorSpeech(voiceOverEnabled: { false }, post: { _, _ in }))
        let project = try project()
        session.load(project)
        session.selection = 0..<2
        session.selectedTracks = [project.tracks[0].id]
        #expect(session.perform(.copy))
        #expect(EditorSession.clipboard?.frameCount == 2)
        session.selectedTracks = Set(project.tracks.map(\.id))
        #expect(session.perform(.copy))
        #expect(EditorSession.clipboard == nil && AudioClipboard.shared.reference.timeline?.tracks.count == 2)
    }

    @Test @MainActor func laterWaveformCopyWinsOverAPendingProjectReference() async throws {
        let previous = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: previous) }
        let speech = EditorSpeech(voiceOverEnabled: { false }, post: { _, _ in })
        let asset = UUID()
        let audio = try AudioClip(samples: [[0.25, 0.5, 1]], sampleRate: 48_000)
        let region = TimelineRegion(asset: asset, name: "Voice", start: 0, source: 0..<3, fadeIn: 3)
        let session = TimelineSession(speech: speech)
        session.load(TimelineProject(tracks: [TimelineTrack(name: "Voice", regions: [region])], assets: [asset: audio]))
        #expect(session.perform(.copy))
        let batchReference = AudioClipboard.shared.reference
        let preparation = try #require(batchReference.preparation)
        let editor = EditorSession(clip: audio, displayName: "New reference", speech: speech.forAnotherEditor())
        editor.select(0..<1)
        editor.perform(.copy)
        await preparation.value
        let reference = try #require(EditorSession.clipboard)
        #expect(reference.frameCount == 1 && reference.interleaved(0..<1) == [0.25])
        #expect(AudioClipboard.shared.reference.timeline == nil)
        #expect(batchReference.audio?.interleaved(0..<3) == [0, 0.25, 1])
    }

    @Test(arguments: [48_000.0, 24_000.0]) @MainActor
    func projectPasteUsesTheLastWaveformCopyAndCanUndo(sourceRate: Double) async throws {
        let previous = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: previous) }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let store = ShortcutStore(defaults: defaults)
        let destination = try project()
        let session = TimelineSession(speech: speech, defaults: defaults)
        session.load(destination)
        session.selection = 2..<3
        session.seek(2)
        var audio = try AudioClip(samples: [[Float](repeating: 0.625, count: 256)], sampleRate: sourceRate)
        audio.cuePoints = [.init(frame: 96, name: "Waveform cue")]
        let editor = EditorSession(clip: audio, displayName: "Waveform", speech: speech.forAnotherEditor(), defaults: defaults)
        defer { editor.close(); session.close() }
        let undo = UndoManager()
        undo.groupsByEvent = false
        session.undoManager = undo
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 480, height: 280),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let lane = LaneResponder(session: session, track: destination.tracks[0])
        lane.shortcuts = store
        let wave = WaveformInput(frame: NSRect(x: 0, y: 100, width: 480, height: 140))
        wave.session = editor
        wave.shortcuts = store
        window.contentView?.addSubview(lane)
        window.contentView?.addSubview(wave)
        func press(_ key: String, code: UInt16) throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 1,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: code))
            try #require(window.firstResponder).keyDown(with: event)
        }

        try #require(window.makeFirstResponder(lane))
        try press("c", code: 8)
        try #require(AudioClipboard.shared.reference.timeline != nil)
        try #require(window.makeFirstResponder(wave))
        try press("c", code: 8)
        try #require(window.makeFirstResponder(lane))
        undo.beginUndoGrouping()
        try press("v", code: 9)
        if sourceRate != destination.sampleRate { await (try #require(session.operation)).value }
        undo.endUndoGrouping()

        let frames = 256 * Int(destination.sampleRate / sourceRate)
        let inserted = try #require(session.project.tracks[0].regions.first { $0.start == 2 })
        let pasted = try #require(session.project.assets[inserted.asset])
        #expect(session.errorMessage == nil && session.selection == 2..<(2 + frames))
        #expect(inserted.source == 0..<frames && pasted.frameCount == frames && pasted.sampleRate == destination.sampleRate)
        #expect(pasted.cuePoints == [.init(frame: 96 * Int(destination.sampleRate / sourceRate), name: "Waveform cue")])
        #expect(abs(pasted.samples(channel: 0, in: (frames / 2)..<(frames / 2 + 1))[0] - 0.625) < 0.001)
        #expect(session.project.tracks[1].regions == destination.tracks[1].regions)
        undo.undo()
        #expect(session.project.tracks[0].regions == destination.tracks[0].regions && !undo.canUndo)
    }

    @Test @MainActor func pendingCopyKeepsTheMostRecentSuccessfulWrite() throws {
        let clipboard = AudioClipboard()
        let earlier = try AudioClip(samples: [[0.25]], sampleRate: 48_000)
        let later = try AudioClip(samples: [[0.75]], sampleRate: 48_000)
        let firstWrite = clipboard.beginWrite()
        let nextWrite = clipboard.beginWrite()
        #expect(clipboard.finish(earlier, for: firstWrite))
        #expect(clipboard.reference.audio?.sampleIdentity == earlier.sampleIdentity)
        let project = TimelineClipboard(audio: later)
        #expect(clipboard.finish(later, timeline: project, for: nextWrite))
        #expect(!clipboard.finish(earlier, for: firstWrite))
        #expect(clipboard.reference.audio?.sampleIdentity == later.sampleIdentity)
        #expect(clipboard.reference.timeline?.tracks == project.tracks)
    }

    @Test @MainActor func projectPasteRetainsCopiedAudioWhenTheDestinationHasTheSameAssetID() throws {
        let previous = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: previous) }
        let session = TimelineSession(speech: EditorSpeech(voiceOverEnabled: { false }, post: { _, _ in }))
        defer { session.close() }
        var destination = try project()
        session.load(destination)
        session.selection = 0..<1
        try #require(session.perform(.copy))
        let originalID = destination.tracks[0].regions[0].asset
        let replacement = try AudioClip.silence(frames: 3, sampleRate: destination.sampleRate, channels: 2)
        destination.assets[originalID] = replacement
        session.load(destination)
        session.seek(destination.duration)
        try #require(session.perform(.paste))
        let clip = try #require(session.project.tracks[0].regions.first { $0.start == destination.duration })
        #expect(clip.asset != originalID)
        #expect(session.project.assets[originalID]?.sampleIdentity == replacement.sampleIdentity)
        #expect(session.project.assets[clip.asset]?.interleaved(0..<1) == [0.1234567890123, 0.25])
    }

    @Test @MainActor func copyingThroughProjectEndKeepsItsNamedCue() throws {
        let previous = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: previous) }
        let session = TimelineSession(speech: EditorSpeech(voiceOverEnabled: { false }, post: { _, _ in }))
        defer { session.close() }
        var source = try project()
        source.tracks.removeLast()
        let end = AudioClip.Cue(frame: source.duration, name: "End")
        source.projectCues = [end]
        session.load(source)
        try #require(session.perform(.copy))
        #expect(AudioClipboard.shared.reference.audio?.cuePoints == [end])

        session.load(TimelineProject())
        try #require(session.perform(.paste))
        #expect(session.project.projectCues == [end])
    }

    @Test(arguments: [true, false]) @MainActor func pasteDuringPlaybackInsertsAtTheKeyEventFrame(trackFocused: Bool) throws {
        let originalMenus = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = originalMenus }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let previous = AudioClipboard.shared.reference
        defer { AudioClipboard.shared.replace(with: previous) }
        let player = SilentTimelinePlayback()
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                      defaults: defaults, transport: player)
        let project = try project()
        session.load(project)
        session.selectedTracks = [project.tracks[0].id]
        session.selection = 2..<3
        #expect(session.perform(.copy))
        let document = TimelineDocument()
        document.attach(session)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 480, height: 280),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        document.addWindowController(NSWindowController(window: window))
        defer { document.close() }
        let store = ShortcutStore(defaults: defaults)
        let menus = ApplicationMenus(shortcuts: store, keyWindow: { window })
        menus.install()
        let lane = LaneResponder(session: session, track: project.tracks[0])
        lane.shortcuts = store
        window.contentView?.addSubview(lane)
        try #require(window.makeFirstResponder(trackFocused ? lane : nil))
        session.position = 1
        player.eventFrame = 3
        player.currentFrame = 4
        session.playing = true
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 1,
                                                  windowNumber: window.windowNumber, context: nil, characters: "v",
                                                  charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
        let handled = InterfaceShortcuts().handle(event, store: store, keyWindow: window)
        if trackFocused {
            #expect(!handled)
            lane.keyDown(with: event)
        } else { #expect(handled) }
        #expect(session.selection == 3..<4)
        let inserted = try #require(session.project.tracks[0].regions.first { $0.start == 3 })
        #expect(inserted.source == 2..<3)
        #expect(session.project.tracks[1].regions == project.tracks[1].regions)
    }

    @Test func longerRightChannelEffectKeepsLeftTimelineAndSelectsItsOutput() async throws {
        let project = try project()
        let target = TimelinePassage(project: project, trackIDs: [project.tracks[0].id], range: 1..<3, channel: .right)
        // Double the duration of the selected right-channel passage and keep the left-channel source in
        // place. Exact left samples expose a misplaced ripple or a conversion through Float32.
        let applied = try await target.applying(name: "Repeat") { input in
            try input.replacing(input.frameCount..<input.frameCount, with: input)
        }
        #expect(applied.selected == 1..<5)
        let newRegion = try #require(applied.project.tracks[0].regions.first { $0.start == 1 })
        let newAudio = try #require(applied.project.assets[newRegion.asset])
        let pcm = newAudio.interleaved(0..<newAudio.frameCount)
        #expect([pcm[0], pcm[2], pcm[4], pcm[6], pcm[8]] == [0.2345678901234, 0.3456789012345, 0.1234567890123, 0.2345678901234, 0.3456789012345])
        let edited = try TimelineMixer.renderTrack(applied.project.tracks[0], in: applied.project, within: 0..<8)
        let original = try TimelineMixer.renderTrack(project.tracks[0], in: project, within: 0..<8)
        #expect(edited[0] == original[0])
        #expect(edited[1] == [0.25, 0.5, -0.125, 0.5, -0.125, 0.25, 0.5, -0.125])
    }

    @Test func overlappingRegionsRetainUntouchedChannelMixPrecision() async throws {
        var project = try project()
        var overlap = project.tracks[0].regions[0]
        overlap.id = UUID()
        overlap.start = 1
        project.tracks[0].regions.append(overlap)
        let track = project.tracks[0]
        let target = TimelinePassage(project: project, trackIDs: [track.id], range: 1..<3, channel: .right)
        let applied = try await target.applying(name: "Invert") { try AudioEffects.invert($0) }
        let region = try #require(applied.project.tracks[0].regions.first { $0.start == 1 })
        let result = try #require(applied.project.assets[region.asset])
        let pcm = result.interleaved(0..<2)
        #expect(pcm[0] == 0.2345678901234 + 0.1234567890123)
        #expect(pcm[2] == 0.3456789012345 + 0.2345678901234)
        #expect(pcm[1] == -0.75 && pcm[3] == -0.375)
    }

}
