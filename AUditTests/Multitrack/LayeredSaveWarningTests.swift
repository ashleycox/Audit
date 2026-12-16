import SwiftUI
import AppKit
import Testing
@testable import AUdit

@MainActor struct LayeredSaveWarningTests {
    @MainActor private struct Fixture {
        let directory: URL
        let wave: URL
        let document: SoundDocument
        let defaults: UserDefaults
        let suite = UUID().uuidString
        static let waveType = "com.microsoft.waveform-audio"

        init() throws {
            directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            wave = directory.appending(path: "Voice.wav")
            try AudioFiles.write(AudioClip(samples: [[0.5, -0.25]], sampleRate: 48_000), to: wave, encoding: .wave)
            defaults = try #require(UserDefaults(suiteName: suite))
            document = try SoundDocument(contentsOf: wave, ofType: Self.waveType)
            document.warningDefaults = defaults
            document.makeWindowControllers()
            document.performTrackCommand(.addMonoTrack)
        }

        func close() {
            document.close()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        func saveAudio(to url: URL, operation: NSDocument.SaveOperationType = .saveOperation) async -> Error? {
            await withCheckedContinuation { continuation in
                document.save(to: url, ofType: Self.waveType, for: operation) { continuation.resume(returning: $0) }
            }
        }
    }

    @MainActor private final class SaveReply: NSObject {
        let callback: (NSDocument, Bool) -> Void
        init(_ callback: @escaping (NSDocument, Bool) -> Void) { self.callback = callback }

        @objc func document(_ document: NSDocument, didSave saved: Bool, contextInfo: UnsafeMutableRawPointer?) {
            callback(document, saved)
        }
    }

    @Test(arguments: [false, true])
    func projectChoiceKeepsWaveAndRemembersOptOutOnlyAfterSaving(cancelDestination: Bool) async throws {
        let f = try Fixture()
        defer { f.close() }
        let original = try Data(contentsOf: f.wave)
        let timeline = try #require(f.document.timelineSession)
        let trackIDs = timeline.project.tracks.map(\.id)
        let package = f.directory.appending(path: "Voice.auditproject")
        var requestedName: String?
        f.document.mixSaveChoice = { [wave = f.wave] url in
            #expect(url == wave)
            return (.project, .application)
        }
        // Offer the same project-save choice in both cases and cancel one at destination selection. The
        // warning preference must remain enabled until publication succeeds.
        f.document.projectDestination = { [defaults = f.defaults] name in
            #expect(WarningPreference.layeredAudioSave.enabled(in: defaults))
            requestedName = name
            return cancelDestination ? nil : package
        }

        let (results, result) = AsyncStream.makeStream(of: Bool.self)
        let reply = SaveReply { document, saved in
            #expect(document === f.document)
            result.yield(saved)
            result.finish()
        }
        defer { withExtendedLifetime(reply) {} }
        f.document.save(withDelegate: reply, didSave: #selector(SaveReply.document(_:didSave:contextInfo:)), contextInfo: nil)
        var iterator = results.makeAsyncIterator()
        let saved = await iterator.next()

        #expect(requestedName?.contains("Voice") == true)
        #expect(saved == !cancelDestination)
        #expect(try Data(contentsOf: f.wave) == original)
        #expect(WarningPreference.layeredAudioSave.enabled(in: f.defaults) == cancelDestination)
        #expect(f.document.fileURL == (cancelDestination ? f.wave : package))
        #expect(f.document.fileType == (cancelDestination ? Fixture.waveType : SoundDocument.projectType))
        #expect(f.document.needsProjectDestination == cancelDestination)
        if cancelDestination {
            #expect(!FileManager.default.fileExists(atPath: package.path))
        } else {
            #expect(try TimelineArchive.read(from: package).tracks.map(\.id) == trackIDs)
        }
    }

    @Test func failedProjectWriteKeepsWaveAndWarning() async throws {
        let f = try Fixture()
        defer { f.close() }
        let original = try Data(contentsOf: f.wave)
        let invalid = f.wave.appending(path: "Voice.auditproject")
        f.document.mixSaveChoice = { _ in (.project, .application) }
        f.document.projectDestination = { _ in invalid }

        let error = try #require(await f.saveAudio(to: f.wave))
        #expect((error as? CocoaError)?.code != .userCancelled)
        #expect(WarningPreference.layeredAudioSave.enabled(in: f.defaults))
        #expect(try Data(contentsOf: f.wave) == original)
        #expect(f.document.fileURL == f.wave && f.document.fileType == Fixture.waveType)
        #expect(f.document.needsProjectDestination && f.document.timelineSession?.busy == false)
    }

    @Test func mixWriteFailureKeepsWarningUntilSuccessfulRetry() async throws {
        let f = try Fixture()
        defer { f.close() }
        let original = try Data(contentsOf: f.wave)
        let timeline = try #require(f.document.timelineSession)
        let track = try #require(timeline.project.tracks.first)
        timeline.updateTrack(track.id, action: "Mute") { $0.muted = true }
        var warnings = 0
        f.document.mixSaveChoice = { _ in
            warnings += 1
            return (.mix, .application)
        }

        // A regular file cannot be the parent of the requested destination.
        let invalid = f.wave.appending(path: "Mix.wav")
        let writeError = await f.saveAudio(to: invalid, operation: .saveToOperation)
        #expect(writeError != nil)
        #expect(WarningPreference.layeredAudioSave.enabled(in: f.defaults))
        #expect(try Data(contentsOf: f.wave) == original)

        let retryError = await f.saveAudio(to: f.wave)
        #expect(retryError == nil)
        #expect(warnings == 2)
        #expect(!WarningPreference.layeredAudioSave.enabled(in: f.defaults))
        #expect(try AudioFiles.read(f.wave).interleaved(0..<2) == [0, 0])
    }
}

extension LayeredSaveWarningTests {
    @Test(arguments: [false, true])
    func projectOnlyWarningFollowsTheFirstSuccessfulPackageSave(fail: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let target = (fail ? fixture.wave : fixture.directory).appending(path: "Audio.auditproject")
        fixture.document.mixSaveChoice = { _ in (.project, .project) }
        fixture.document.projectDestination = { _ in target }
        let error = await fixture.saveAudio(to: fixture.wave)
        #expect((error != nil) == fail)
        let scope = try #require(fixture.document.timelineSession?.preferences)
        #expect(scope.overrides(key: WarningPreference.layeredAudioSave.rawValue) == !fail)
        #expect(WarningPreference.layeredAudioSave.enabled(in: fixture.defaults))
        if !fail {
            let other = TimelineDocument()
            defer { other.close() }
            try other.read(from: target, ofType: SoundDocument.projectType)
            other.makeWindowControllers()
            let timeline = try #require(other.session)
            #expect(!WarningPreference.layeredAudioSave.enabled(in: timeline.defaults))
            #expect(!fixture.document.isDocumentEdited)
        }
    }

    @Test func restoreOneWarningLeavesShortcutPolicyAlone() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let defaults = fixture.defaults
        let store = ShortcutStore(defaults: defaults)
        store.warnAboutVoiceOverShortcuts = false
        WarningPreference.layeredAudioSave.setEnabled(false, in: defaults)
        let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let view = GeneralSettings(defaults: defaults, shortcuts: store, speech: speech).defaultAppStorage(defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.identifier = .init("AUdit.Surface.AUdit Settings")
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 640, height: 500))
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "settings-warnings", appearance: .aqua)
        try captureQualityWindow(window, name: "settings-warnings-dark", appearance: .darkAqua)
        let target = ShortcutTarget(kind: "control", context: "AUdit Settings", name: "settingReview.warnMix", action: "Activate")
        let restore = try #require(InterfaceShortcuts().controls(in: window).first { $0.target == target })
        #expect(restore.perform())
        #expect(WarningPreference.layeredAudioSave.enabled(in: defaults))
        #expect(!store.warnAboutVoiceOverShortcuts)
    }
}

extension LayeredSaveWarningTests {
    @Test func reviewFollowsTheActualEncoderAndLeavesOrdinaryPCMSavesQuiet() throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let input = try AudioFiles.read(fixture.wave)
        let options = EncoderSettings(encoding: .wave)
        let same = AudioSaveReview(audio: input, options: options)
        #expect(!same.changesFormat)
        #expect(same.summary.contains("24-bit integer"))
        #expect(same.summary.contains("mono"))

        var project = LayeredSound.project(from: input, name: "Voice", defaults: fixture.defaults)
        project.tracks[0].pan = 1
        let mix = AudioSaveReview(audio: input, options: options, project: project)
        #expect(mix.changesFormat)
        #expect(mix.summary.contains("stereo"))
        let url = fixture.directory.appending(path: "audit-demo.wav")
        let alert = LayeredSaveWarning.alert(for: url, summary: mix.summary)
        #expect(alert.informativeText.contains(mix.summary))
        // An offscreen alert can receive the default application icon one
        // display pass late. Use the same bundled image for both captures.
        alert.icon = RecordingMenuController.applicationIcon
        alert.layout()
        try captureQualityWindow(alert.window, name: "save-mix", appearance: .aqua)
        try captureQualityWindow(alert.window, name: "save-mix-dark", appearance: .darkAqua)
    }

    @Test func lossySaveExplainsUnsupportedMarkersAndTheSeparateCopy() throws {
        var audio = try AudioClip(samples: [[0.1, -0.2]], sampleRate: 44100)
        audio.cuePoints = [.init(frame: 0, name: "First")]
        let review = AudioSaveReview(audio: audio, options: EncoderSettings(encoding: .opus, sampleRate: 48000))
        #expect(review.changesFormat)
        #expect(review.summary.contains("lossy re-encoding"))
        #expect(review.summary.contains("1 marker omitted"))
        #expect(review.summary.contains(48000.formatted()))
        let alert = AudioSaveReview.replacementAlert(for: URL(fileURLWithPath: "/audit-demo.opus"), messages: [review.summary])
        #expect(alert.buttons.map(\.title) == ["Save", "Save a Separate Copy…", "Cancel"])
        alert.icon = RecordingMenuController.applicationIcon
        alert.layout()
        try captureQualityWindow(alert.window, name: "save-copy", appearance: .aqua)
        try captureQualityWindow(alert.window, name: "save-copy-dark", appearance: .darkAqua)
    }

    @Test func separateCopyCannotOverwriteAnOriginalOrItsHardLink() async throws {
        let f = try Fixture()
        defer { f.close() }
        let link = f.directory.appending(path: "link.wav")
        try FileManager.default.linkItem(at: f.wave, to: link)
        let previous = try Data(contentsOf: f.wave)
        let input = try AudioClip(samples: [[0.25, -0.5, 0]], sampleRate: 48000)
        let options = EncoderSettings(encoding: .wave)
        for target in [f.wave, link] {
            await #expect(throws: ToolFailure.self) {
                try await AudioSaveReview.saveCopy(input, settings: options, encoded: nil, to: target)
            }
            #expect(try Data(contentsOf: target) == previous)
        }
        let destination = f.directory.appending(path: "copy.wav")
        try await AudioSaveReview.saveCopy(input, settings: options, encoded: nil, to: destination)
        #expect(try AudioFiles.read(destination).samples(channel: 0, in: 0..<3) == [0.25, -0.5, 0])
        #expect(try Data(contentsOf: f.wave) == previous)
    }
}
