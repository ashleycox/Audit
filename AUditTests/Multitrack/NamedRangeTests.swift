import AppKit
import AVFAudio
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct NamedRangeTests {
    @Test func aProjectStoresOverlappingNamedRangesAndOlderManifestsOpenWithoutThem() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Named ranges \(UUID().uuidString).auditproject")
        defer { try? FileManager.default.removeItem(at: folder) }
        var project = try projectWithAudio()
        let first = try #require(TimelineNamedRange(name: "First answer", frames: 1..<12))
        // Give overlapping ranges the same label. The archive must keep both entries and their original
        // bounds independently of the display names.
        let second = try #require(TimelineNamedRange(name: "First answer", frames: 9..<20))
        project.namedRanges = [first, second]
        try TimelineArchive.write(project, to: folder)
        let reopened = try TimelineArchive.read(from: folder)
        #expect(reopened.namedRanges == [first, second])
        #expect(reopened.assets.values.first?.interleaved(0..<20) == project.assets.values.first?.interleaved(0..<20))
        let manifest = folder.appending(path: ProjectPreviewSummary.manifestFilename)
        var older = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        older.removeValue(forKey: "namedRanges")
        for version in 1...2 {
            older["version"] = version
            try JSONSerialization.data(withJSONObject: older).write(to: manifest)
            #expect(try TimelineArchive.read(from: folder).namedRanges.isEmpty)
        }
    }

    @Test func invalidNamedRangeBoundsAreRejectedWhileDecoding() throws {
        let wrongOrder = Data("""
            {"id":"\(UUID().uuidString)","name":"Invalid","start":12,"finish":5}
            """.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(TimelineNamedRange.self, from: wrongOrder) }
    }

    @Test func waveformSaveReopensOverlappingRangesAndDeletingTheLastRangeClearsTheFile() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Interview.wav")
        try AudioFiles.write(try AudioClip(samples: [(0..<20).map { Float($0) / 32 }], sampleRate: 8_000), to: url)
        let original = try Data(contentsOf: url)
        let type = "com.microsoft.waveform-audio"
        let document = try SoundDocument(contentsOf: url, ofType: type)
        defer { document.close() }
        document.makeWindowControllers()
        let editor = try #require(document.session)
        editor.select(2..<15)
        editor.perform(.saveNamedRange)
        #expect(editor.navigation.dialog == .nameRange(2..<15))
        try #require(editor.saveNamedRange("Answer", frames: 2..<15))
        try #require(editor.saveNamedRange("Short answer", frames: 6..<12))
        try await document.save(to: url, ofType: type, for: .saveOperation)
        #expect(try Data(contentsOf: url) == original)

        let reopened = try SoundDocument(contentsOf: url, ofType: type)
        defer { reopened.close() }
        reopened.makeWindowControllers()
        let copy = try #require(reopened.session)
        #expect(copy.namedRanges == editor.namedRanges)
        for range in copy.namedRanges { copy.deleteNamedRange(range) }
        try await reopened.save(to: url, ofType: type, for: .saveOperation)
        let audio = try AudioFiles.read(url)
        #expect(WaveformRangeMetadata.read(from: url, audio: audio).isEmpty)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func waveformRangesFollowTimeEditsAndUndoRestoresTheirBounds() throws {
        let editor = EditorSession(clip: try .silence(frames: 20, sampleRate: 8_000, channels: 1), displayName: "Interview",
                                   speech: EditorSpeech(voiceOverEnabled: { false }, post: { _, _ in }))
        let undo = UndoManager()
        undo.groupsByEvent = false
        editor.undoManager = undo
        defer { editor.close() }
        undo.beginUndoGrouping()
        try #require(editor.saveNamedRange("Answer", frames: 2..<15))
        try #require(editor.saveNamedRange("Retake", frames: 6..<12))
        undo.endUndoGrouping()
        let ranges = editor.namedRanges
        editor.select(0..<4)
        undo.beginUndoGrouping()
        editor.perform(.deleteSelection)
        undo.endUndoGrouping()
        #expect(editor.namedRanges.map(\.frames) == [0..<11, 2..<8])
        undo.undo()
        #expect(editor.namedRanges == ranges)
    }

    @Test func exportOfSelectedNamedRangesWritesTheNamedOverlappingPassages() async throws {
        var clip = try AudioClip(samples: [(0..<20).map { Float($0) / 32 }], sampleRate: 8_000)
        let first = try #require(TimelineNamedRange(name: "Answer", frames: 2..<15))
        let second = try #require(TimelineNamedRange(name: "Short answer", frames: 6..<12))
        let excluded = try #require(TimelineNamedRange(name: "Outtake", frames: 16..<20))
        clip.namedRanges = [first, second, excluded]
        let source = ExportSource.waveform(clip, 0..<0, [0])
        let plan = try ExportPlan(source: source, scope: .sound, documentName: "Interview", pattern: "{range_name}",
                                  settings: [EncoderSettings(encoding: .wave)],
                                  interval: .init(time: .namedRanges, rangeIDs: [first.id, second.id]))
        #expect(plan.files.map(\.relativePath) == ["Answer.wav", "Short answer.wav"])
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let review = try await ExportReview.inspect(plan, folder: folder, collision: .stop)
        let outputs = try await ExportWriter.writeReviewed(plan, to: folder, collision: .stop, expected: review.directoryID) { _, _ in }
        #expect(outputs.count == 2)
        for (output, expected) in zip(outputs, [first, second]) {
            let rendered = try AudioFiles.read(output.url)
            #expect(rendered.interleaved(0..<rendered.frameCount) == clip.interleaved(expected.frames))
        }
    }

    @Test func allTrackRippleDeletionTranslatesAndContractsOverlapsWithUndo() throws {
        var project = TimelineProject(tracks: [TimelineTrack(name: "Track 1", retainedEnd: 100), TimelineTrack(name: "Track 2", retainedEnd: 100)])
        let spanning = try #require(TimelineNamedRange(name: "Spanning", frames: 20..<55))
        let within = try #require(TimelineNamedRange(name: "Within", frames: 32..<37))
        let later = try #require(TimelineNamedRange(name: "Later", frames: 45..<58))
        project.namedRanges = [spanning, within, later]
        var partial = project
        try partial.delete(30..<40, in: [project.tracks[0].id], closeGap: true)
        #expect(partial.namedRanges == project.namedRanges)
        let session = try makeSession()
        let history = UndoManager()
        history.groupsByEvent = false
        session.undoManager = history
        session.load(project)
        defer { session.close() }
        session.selection = 30..<40
        history.beginUndoGrouping()
        try #require(session.perform(.deleteAllTracks))
        history.endUndoGrouping()
        #expect(session.project.namedRanges.map(\.id) == [spanning.id, later.id])
        #expect(session.project.namedRanges.map(\.frames) == [20..<45, 35..<48])
        history.undo()
        #expect(session.project.namedRanges == project.namedRanges)
        #expect(session.selection == 30..<40)
    }

    @Test func projectWidePasteKeepsBoundaryAffinityAndExpandsOnlySpanningRanges() throws {
        var project = TimelineProject(sampleRate: 8_000, tracks: [TimelineTrack(name: "Track", retainedEnd: 100)])
        let before = try #require(TimelineNamedRange(name: "Before", frames: 10..<40))
        let spanning = try #require(TimelineNamedRange(name: "Spanning", frames: 20..<55))
        let after = try #require(TimelineNamedRange(name: "After", frames: 40..<58))
        project.namedRanges = [before, spanning, after]
        let session = try makeSession()
        session.load(project)
        defer { session.close() }
        let clipboard = AudioClipboard.shared
        let old = clipboard.reference
        defer { clipboard.replace(with: old.audio, timeline: old.timeline) }
        clipboard.replace(with: try .silence(frames: 8, sampleRate: project.sampleRate, channels: 1))
        session.seek(40)
        try #require(session.perform(.paste))
        #expect(session.project.namedRanges.map(\.id) == [before.id, spanning.id, after.id])
        #expect(session.project.namedRanges.map(\.frames) == [10..<40, 20..<63, 48..<66])
    }

    @Test func movingAudioToANewTrackDoesNotDeleteTheNamedRangeAtItsOriginalTime() throws {
        var project = try projectWithAudio()
        let named = try #require(TimelineNamedRange(name: "Answer", frames: 4..<11))
        project.namedRanges = [named]
        let session = try makeSession()
        session.load(project)
        defer { session.close() }
        // Move exactly the passage covered by the named range. Moving a clip to another track leaves the
        // range anchored to its original timeline time.
        session.selection = named.frames
        try #require(session.perform(.moveSelectionCloseGap))
        #expect(session.project.tracks.count == 2)
        #expect(session.project.namedRanges == [named])
    }

    @Test func namedRangeCommandsKeepTheProjectEditTargetAndSeedNormalExport() async throws {
        let session = try makeSession()
        defer { session.close() }
        #expect(!session.canPerform(.saveNamedRange) && !session.canPerform(.browseNamedRanges))
        session.load(try projectWithAudio())
        session.selection = 3..<9
        try #require(session.perform(.saveNamedRange))
        #expect(session.navigationDialog == .nameRange(3..<9))
        #expect(!session.saveNamedRange(" \n", frames: 3..<9))
        try #require(session.saveNamedRange(" Answer ", frames: 3..<9))
        let original = try #require(session.project.namedRanges.first)
        #expect(original.name == "Answer")
        try #require(session.renameNamedRange(original, to: "Interview"))
        let renamed = try #require(session.project.namedRanges.first)
        #expect(renamed.id == original.id && renamed.frames == original.frames)
        session.selection = 1..<5
        session.seek(7)
        let target = session.selectedTracks
        try #require(session.perform(.browseNamedRanges))
        #expect(session.navigationDialog == .namedRanges)
        let options = try #require(session.exportNamedRange(renamed))
        defer { options.close() }
        let plan = try options.plan.get()
        #expect(plan.scope == .project && plan.interval.time == .brackets)
        let exportedItem = try #require(plan.items.first)
        #expect(exportedItem.range == 3..<9)
        let exported = try await plan.source.render(exportedItem, scope: plan.scope, unavailable: [])
        #expect(exported.frameCount == 6)
        let samples = (3..<9).flatMap { frame in [Double(frame) / 32, Double(frame) / 32] }
        #expect(exported.interleaved(0..<6) == samples)
        #expect(session.selection == 1..<5 && session.position == 7)
        try #require(session.recallNamedRange(renamed))
        #expect(session.selection == 3..<9 && session.position == 7 && session.selectedTracks == target)
        session.busy = true
        #expect(!session.canUseNamedRange(renamed) && !session.canPerform(.saveNamedRange))
    }

    @Test func loopBuffersRepeatTheSelectedFramesAcrossPassBoundaries() async throws {
        let project = try projectWithAudio()
        let source = try await TimelinePlaybackSource.prepare(project)
        let loop = try PlaybackSequence([5..<8], repeatBeginningAt: 0)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: project.sampleRate, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 7))
        buffer.frameLength = 7
        try #require(try source.fill(buffer, sequence: loop, offset: 2))
        let planes = try #require(buffer.floatChannelData)
        let actual = Array(UnsafeBufferPointer(start: planes[0], count: 7))
        #expect(actual == [7, 5, 6, 7, 5, 6, 7].map { Float($0) / 32 })
    }

    @Test func playingAndStoppingAProjectRangeKeepsThePlayheadAndBrackets() async throws {
        let player = SilentTimelinePlayback()
        let session = try makeSession(player: player)
        defer { session.close() }
        var project = try projectWithAudio()
        let range = try #require(TimelineNamedRange(name: "Answer", frames: 5..<8))
        project.namedRanges = [range]
        session.load(project)
        session.selection = 1..<12
        session.seek(3)
        session.auditionNamedRange(range, looping: true)
        await session.playbackRequest?.value
        #expect(session.auditioningNamedRange && session.status == "Looping named range")
        #expect(player.bounds == 5..<8 && session.position == 3 && session.selection == 1..<12)
        session.stopNamedRangeAudition()
        #expect(!player.isRunning && session.status == "Stopped" && session.position == 3)
    }

    @Test func namedRangesWindowSupportsSearchAndRecallThroughItsShortcutTargets() async throws {
        let session = try makeSession()
        defer { session.close() }
        var project = try projectWithAudio()
        project.namedRanges = [try #require(TimelineNamedRange(name: "Room tone", frames: 0..<4)),
                               try #require(TimelineNamedRange(name: "First answer", frames: 3..<9))]
        session.load(project)
        let browser = NamedRangesView(session: session)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(browser))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 520, height: 380))
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        await Task.yield()
        let router = InterfaceShortcuts()
        let scope = NamedRangesView.scope
        #expect(NamedRangesView.shortcutTargets.isSubset(of: Set(router.controls(in: window).map(\.target))))
        let search = ShortcutTarget(kind: "control", context: scope, name: "namedRanges.search", action: "Focus")
        try #require(router.controls(in: window).first { $0.target == search }?.perform() == true)
        let field = try #require(window.firstResponder as? NSTextView)
        field.insertText("First", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        let recall = ShortcutTarget(kind: "control", context: scope, name: "namedRanges.recall", action: "Activate")
        try #require(router.controls(in: window).first { $0.target == recall }?.perform() == true)
        #expect(session.selection == 3..<9)
        try captureQualityWindow(window, name: "named-ranges-light", appearance: .aqua)
        try captureQualityWindow(window, name: "named-ranges-dark", appearance: .darkAqua)

        let export = ShortcutTarget(kind: "control", context: scope, name: "namedRanges.export", action: "Activate")
        try #require(router.controls(in: window).first { $0.target == export }?.perform() == true)
        await Task.yield()
        window.setContentSize(.init(width: 660, height: 560))
        content.layoutSubtreeIfNeeded()
        let rangePicker = ShortcutTarget(kind: "control", context: "Export Audio", name: "export.timeRange", action: "Activate")
        #expect(router.controls(in: window).contains { $0.target == rangePicker })
        try captureQualityWindow(window, name: "named-range-export-light", appearance: .aqua)
    }

    @Test func waveformNamedRangesOpenTheExportChecklistThroughTheBrowser() async throws {
        let player = SilentPlayback()
        let editor = EditorSession(clip: try .silence(frames: 80_000, sampleRate: 8_000, channels: 1), displayName: "Interview.wav",
                                   speech: EditorSpeech(voiceOverEnabled: { false }, post: { _, _ in }), audio: player)
        defer { editor.close() }
        try #require(editor.saveNamedRange("Answer", frames: 12_000..<60_000))
        // Save two overlapping passages and keep both separate from the current selection. The browser must
        // carry the chosen named ranges to the export checklist.
        try #require(editor.saveNamedRange("Short answer", frames: 24_000..<47_000))
        editor.seek(to: 4_000)
        editor.select(0..<8_000)
        let range = try #require(editor.namedRanges.first)
        editor.auditionNamedRange(range, looping: true)
        #expect(player.isRunning && editor.transportLabel == "Looping named range" && editor.audiblePosition == 4_000)
        editor.stopNamedRangeAudition()
        #expect(!player.isRunning && editor.position == 4_000 && editor.selection == 0..<8_000)
        let browser = NamedRangesView(session: editor).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(browser))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 520, height: 380))
        let content = try #require(window.contentView)
        content.layoutSubtreeIfNeeded()
        await Task.yield()
        try captureQualityWindow(window, name: "waveform-named-ranges-light", appearance: .aqua)
        let target = ShortcutTarget(kind: "control", context: NamedRangesView.scope, name: "namedRanges.exportMultiple", action: "Activate")
        let router = InterfaceShortcuts()
        try #require(router.controls(in: window).first { $0.target == target }?.perform() == true)
        window.setContentSize(.init(width: 660, height: 560))
        await Task.yield()
        content.layoutSubtreeIfNeeded()
        let exportRow = ShortcutTarget(kind: "control", context: "Export Audio", name: "export.range." + range.id.uuidString, action: "Activate")
        #expect(router.controls(in: window).contains { $0.target == exportRow })
        try captureQualityWindow(window, name: "waveform-named-ranges-export-dark", appearance: .darkAqua)
    }

    @Test func theNameSheetSavesTheCapturedSelectionThroughItsControls() throws {
        let session = try makeSession()
        defer { session.close() }
        session.load(TimelineProject(sampleRate: 8_000, tracks: [TimelineTrack(name: "Interview", retainedEnd: 120_000)]))
        let frames = 8_000..<48_000
        let view = NamedRangeNameSheet(frames: frames, rate: session.rate, renaming: false,
                                      apply: { session.saveNamedRange($0, frames: frames) }, name: "")
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 360, height: 176))
        window.contentView?.layoutSubtreeIfNeeded()
        let shortcutScope = NamedRangeNameSheet.saveScope
        let router = InterfaceShortcuts()
        let save = ShortcutTarget(kind: "control", context: shortcutScope, name: "namedRange.apply", action: "Activate")
        let name = ShortcutTarget(kind: "control", context: shortcutScope, name: "namedRange.name", action: "Focus")
        let controls = router.controls(in: window)
        #expect(controls.first { $0.target == save }?.perform() == false)
        try #require(controls.first { $0.target == name }?.perform() == true)
        let edit = try #require(window.firstResponder as? NSTextView)
        edit.insertText("First answer", replacementRange: NSRange(location: 0, length: edit.string.utf16.count))
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "named-range-name-light", appearance: .aqua)
        try captureQualityWindow(window, name: "named-range-name-dark", appearance: .darkAqua)
        try #require(router.controls(in: window).first { $0.target == save }?.perform() == true)
        #expect(session.project.namedRanges.first?.name == "First answer" && session.project.namedRanges.first?.frames == frames)
    }

    private func makeSession(player: SilentTimelinePlayback = SilentTimelinePlayback()) throws -> TimelineSession {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        return TimelineSession(speech: speech, defaults: defaults, transport: player)
    }

    private func projectWithAudio() throws -> TimelineProject {
        let id = UUID()
        let samples = (0..<20).map { Float($0) / 32 }
        let clip = try AudioClip(samples: [samples, samples], sampleRate: 8_000)
        return TimelineProject(sampleRate: clip.sampleRate, tracks: [TimelineTrack(name: "Interview", regions: [
            .init(asset: id, name: "Recording", start: 0, source: 0..<20)
        ])], assets: [id: clip])
    }
}
