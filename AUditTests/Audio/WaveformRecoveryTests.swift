import AppKit
import Testing
@testable import AUdit

@MainActor struct WaveformRecoveryTests {
    private let mp3Type = "public.mp3"

    private func folder() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func mp3(in folder: URL) throws -> URL {
        let url = folder.appending(path: "Voice.mp3")
        let samples = (0..<6400).map { Float(sin(Double($0) / 5) / 2) }
        let clip = try AudioClip(samples: [samples, samples.map { -$0 }], sampleRate: 32_000)
        var settings = EncoderSettings(encoding: .mp3)
        settings.mp3Mode = .constant
        settings.bitrate = 160_000
        try AudioFiles.write(clip, to: url, settings: settings)
        return url
    }

    /// Copy the completed recovery before closing the first instance. A clean
    /// close can remove AppKit's working copy; a crash leaves it on disk.
    private func autosave(_ document: SoundDocument, in folder: URL) async throws -> URL {
        document.updateChangeCount(.changeDone)
        try await document.autosave(withImplicitCancellability: false)
        let autosaved = try #require(document.autosavedContentsFileURL)
        let copy = folder.appending(path: "Recovered.auditrecovery")
        try FileManager.default.copyItem(at: autosaved, to: copy)
        return copy
    }

    // The background host deliberately has no Launch Services file associations.
    // Exercise AppKit's reopening initializer with the type declared by the app.
    @concurrent private static func readRecovery(original: URL?, contents: URL, type: String) async throws -> SoundDocument {
        try SoundDocument.reopen(original: original, contents: contents, type: type)
    }

    private func reopen(_ url: URL?, contents: URL) async throws -> SoundDocument {
        let type = contents.pathExtension == "mp3" ? mp3Type : WaveformRecovery.type
        let sound = try await Self.readRecovery(original: url, contents: contents, type: type)
        sound.makeWindowControllers()
        return sound
    }

    @MainActor private final class SaveObserver: NSObject {
        var continuation: CheckedContinuation<Bool, Never>?

        func save(_ document: SoundDocument) async -> Bool {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                document.save(withDelegate: self, didSave: #selector(finished(_:didSave:contextInfo:)), contextInfo: nil)
            }
        }

        @objc private func finished(_ document: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
            continuation?.resume(returning: didSave)
            continuation = nil
        }
    }

    @Test func editedMP3RecoversExactSamplesAndNamedCuesThenSavesInItsSourceEncoding() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        // Keep the original encoded bytes alongside the working document. The recovery comparison can then
        // distinguish exact working samples from the bytes produced by the later native-format save.
        let source = try mp3(in: folder), original = try Data(contentsOf: source)
        let document = try SoundDocument(contentsOf: source, ofType: mp3Type)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); document.close() }
        document.makeWaveformEditor = { clip, name in
            EditorSession(clip: clip, displayName: name, speech: EditorSpeech(defaults: defaults, post: { _, _ in }), defaults: defaults)
        }
        document.makeWindowControllers()
        let editor = try #require(document.session)
        editor.select(300..<900)
        editor.perform(.deleteSelection)
        editor.seek(to: 1024)
        editor.perform(.addCue)
        editor.editCue(at: 1024, to: 1024, name: "Breath")
        editor.select(500..<1500)
        editor.setChannelScope(IndexSet(integer: 1))
        let expected = editor.clip
        let contents = try await autosave(document, in: folder)
        #expect(try Data(contentsOf: source) == original)
        let restored = try await reopen(source, contents: contents)
        defer { restored.close() }
        let session = try #require(restored.session)
        #expect(restored.fileURL?.standardizedFileURL == source.standardizedFileURL)
        #expect(restored.fileType == mp3Type)
        #expect(restored.undoHistory.savedID == nil)
        #expect(!restored.writableTypes(for: .saveAsOperation).contains(WaveformRecovery.type))
        #expect(session.clip.frameCount == expected.frameCount)
        #expect(session.clip.sampleRate == expected.sampleRate)
        #expect(session.clip.interleaved(0..<session.clip.frameCount) == expected.interleaved(0..<expected.frameCount))
        #expect(session.clip.cuePoints == [.init(frame: 1024, name: "Breath")])
        #expect(session.position == 1024 && session.selection == 500..<1500 && session.selectedChannels == [1])
        #expect(session.clip.sourceFormat == expected.sourceFormat)

        var confirmed = false
        restored.confirmAudioReplacement = { url, _, encoding, notice, encoder, copy in
            #expect(url.standardizedFileURL == source.standardizedFileURL && encoding == .mp3 && copy == nil)
            #expect(encoder?.bitrate == 160_000 && encoder?.mp3Mode == .constant)
            #expect(notice?.contains("lossy") == true && notice?.contains("omit") == false)
            confirmed = true
            return false
        }
        #expect(await SaveObserver().save(restored))
        #expect(restored.undoHistory.savedID == restored.undoHistory.currentID)
        #expect(confirmed)
        let saved = try AudioFiles.read(source)
        #expect(try EncoderSettings.source(at: source, clip: saved).bitrate == 160_000)
        #expect(saved.cuePoints == [.init(frame: 1024, name: "Breath")])
        #expect(try Data(contentsOf: source) != original)
    }

    @Test func metadataOnlyRecoveryPreservesEncodedPacketsOnTheNextSave() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try mp3(in: folder)
        let packets = try EncodedAudioFingerprint.read(source, encoding: .mp3)
        let document = try SoundDocument(contentsOf: source, ofType: mp3Type)
        defer { document.close() }
        document.makeWindowControllers()
        let editor = try #require(document.session)
        var audio = editor.clip
        var info = try #require(audio.sourceFormat?.fileInformation)
        var tags = info.values
        tags.text["TITLE"] = ["First interview"]
        info.update(tags)
        audio.sourceFormat?.fileInformation = info
        editor.change(to: audio, playhead: 0, selected: 0..<audio.frameCount, name: "File Information")
        let contents = try await autosave(document, in: folder)
        let restored = try await reopen(source, contents: contents)
        defer { restored.close() }
        restored.confirmAudioReplacement = { _, _, _, _, _, _ in
            Issue.record("Tag-only save required encoding again")
            throw CocoaError(.userCancelled)
        }
        let fileInfo = restored.session?.clip.sourceFormat?.fileInformation
        #expect(fileInfo == info)
        try await restored.save(to: source, ofType: mp3Type, for: .saveOperation)
        #expect(try EncodedAudioFingerprint.read(source, encoding: .mp3) == packets)
        #expect(try EmbeddedSoundInfo.read(source)?.values.text["TITLE"] == ["First interview"])
    }

    @Test func anUntitledEmptyWaveformKeepsItsNativeSaveTypeAndFrameZeroCue() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = SoundDocument()
        defer { document.close() }
        let waveType = "com.microsoft.waveform-audio"
        document.fileType = waveType
        document.makeWindowControllers()
        let editor = try #require(document.session)
        editor.setCuePoints([.init(frame: 0, name: "Start")])
        let contents = try await autosave(document, in: folder)
        #expect(document.fileURL == nil)
        let restored = try await reopen(nil, contents: contents)
        defer { restored.close() }
        #expect(restored.fileURL == nil && restored.fileType == waveType)
        #expect(restored.session?.clip.cuePoints == [.init(frame: 0, name: "Start")])
        let destination = folder.appending(path: "Empty.wav")
        try await restored.save(to: destination, ofType: waveType, for: .saveAsOperation)
        #expect(try AudioFiles.read(destination).cuePoints == [.init(frame: 0, name: "Start")])
    }

    @Test func aChangedEncodedSourceStillRecoversTheEditedMetadataAndWorkingSamples() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try mp3(in: folder)
        let retained = try #require(OriginalAudioFile(source))
        var clip = try AudioFiles.read(source)
        let encoder = try EncoderSettings.source(at: source, clip: clip)
        // Capture the original encoded revision before changing metadata and replacing the source. Recovery
        // must retain the edit and working samples when that encoded source can no longer be reused.
        let revision = SavedAudioRevision(retained, clip: clip, settings: encoder)
        var info = try #require(clip.sourceFormat?.fileInformation)
        var fields = info.values
        fields.text["TITLE"] = ["Retained title"]
        info.update(fields)
        clip.sourceFormat?.fileInformation = info
        let copy = try #require(revision.copy(for: clip, settings: encoder))
        let changed = try FileHandle(forWritingTo: source)
        try changed.truncate(atOffset: 0)
        try changed.close()

        let archive = WaveformRecovery(), url = folder.appending(path: "Voice.auditrecovery")
        try archive.write(.init(audio: clip, documentType: mp3Type, encoder: encoder, location: nil, encoded: copy), to: url)
        let (restored, encoded) = try archive.read(from: url)
        #expect(encoded == nil)
        #expect(restored.audio.sourceFormat?.fileInformation == info)
        #expect(restored.audio.interleaved(0..<restored.audio.frameCount) == clip.interleaved(0..<clip.frameCount))
    }

    @Test func aFailedReplacementLeavesTheLastValidRecoveryIntact() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Interview.auditrecovery")
        let values: [Double] = [(0.25).nextUp, (-0.25).nextDown, 1.125, -1.25]
        let audio = try AudioClip(stored: values.withUnsafeBytes { Data($0) }, frames: 2, rate: 96_000, channels: 2)
        let archive = WaveformRecovery(), type = "com.microsoft.waveform-audio"
        try archive.write(.init(audio: audio, documentType: type, encoder: nil, location: nil, encoded: nil), to: url)
        let invalid = WaveformRecovery.Location(position: 3, selection: 0..<2, channels: nil)
        #expect(throws: (any Error).self) {
            try archive.write(.init(audio: .empty, documentType: type, encoder: nil, location: invalid, encoded: nil), to: url)
        }
        let (restored, _) = try archive.read(from: url)
        #expect(restored.audio.interleaved(0..<2).map(\.bitPattern) == values.map(\.bitPattern))
    }

    @Test func editsDuringARecoveryWriteRemainUnsavedAndOutsideTheEarlierSnapshot() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try mp3(in: folder)
        let document = try SoundDocument(contentsOf: source, ofType: mp3Type)
        defer { document.close() }
        document.makeWindowControllers()
        let editor = try #require(document.session), undo = try #require(document.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        editor.editCue(at: 4, to: 4, name: "First cue")
        undo.endUndoGrouping()
        let write = document.writeWaveformRecovery
        defer { document.writeWaveformRecovery = write }
        let edit: @MainActor @Sendable () -> Void = {
            #expect(editor.canPerform(.addCue))
            let canSave = document.canSaveAudioDocument
            #expect(!canSave)
            undo.beginUndoGrouping()
            editor.editCue(at: 8, to: 8, name: "Second cue")
            undo.endUndoGrouping()
        }
        document.writeWaveformRecovery = { snapshot, destination in
            let edited = DispatchSemaphore(value: 0)
            Task { @MainActor in edit(); edited.signal() }
            guard edited.wait(timeout: .now() + 5) == .success else {
                throw TimelineFailure.invalid("AppKit kept the editor blocked during the recovery write.")
            }
            try write(snapshot, destination)
        }
        // Use the native callback without introducing another change count.
        try await document.autosave(withImplicitCancellability: false)
        let contents = try #require(document.autosavedContentsFileURL)
        #expect(document.hasUnautosavedChanges)
        #expect(document.canSaveAudioDocument)
        #expect(editor.clip.cueFrames == [4, 8])
        let (earlier, _) = try WaveformRecovery().read(from: contents)
        #expect(earlier.audio.cueFrames == [4])

        document.writeWaveformRecovery = write
        try await document.autosave(withImplicitCancellability: false)
        let later = try WaveformRecovery().read(from: #require(document.autosavedContentsFileURL)).0
        #expect(later.audio.cueFrames == [4, 8])
        #expect(!document.hasUnautosavedChanges)
    }

    @Test func aSourceFormatRecoveryFromAnEarlierVersionStillReopens() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try mp3(in: folder), contents = folder.appending(path: "Older autosave.mp3")
        try FileManager.default.copyItem(at: source, to: contents)
        let restored = try await reopen(source, contents: contents)
        defer { restored.close() }
        #expect(restored.session?.clip.frameCount == 6400 && restored.fileType == mp3Type)
    }
}

extension WaveformRecoveryTests {
    /// Background tests use a separate application bundle. AppKit consults
    /// that bundle when an untitled document needs its initial save type.
    @Test func untitledDocumentsHaveWritableDefaults() {
        let sound = SoundDocument()
        let project = TimelineDocument()
        defer { sound.close(); project.close() }
        #expect(sound.writableTypes(for: .saveAsOperation).contains("com.microsoft.waveform-audio"))
        #expect(project.writableTypes(for: .saveAsOperation).contains(SoundDocument.projectType))
    }
}
