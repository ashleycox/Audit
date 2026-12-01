import AppKit
import Testing
@testable import AUdit

@MainActor struct LayeredSoundRecoveryTests {
    private let directory: URL
    private let source: URL
    private let archive: URL
    private let defaults: UserDefaults
    private let domain = UUID().uuidString
    private let mp3 = "public.mp3"

    init() throws {
        directory = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        source = directory.appending(path: "Interview.mp3")
        archive = directory.appending(path: "Working Copy.auditproject")
        defaults = try #require(UserDefaults(suiteName: domain))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    private func cleanup() {
        defaults.removePersistentDomain(forName: domain)
        try? FileManager.default.removeItem(at: directory)
    }

    private func attachEditor(_ document: SoundDocument) {
        document.warningDefaults = defaults
        document.makeWaveformEditor = { clip, name in
            EditorSession(clip: clip, displayName: name, speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }), defaults: defaults)
        }
        document.makeWindowControllers()
    }

    private func saveRecovery(legacy: Bool = false) async throws -> Int {
        let samples = (0..<6400).map { Float(sin(Double($0) / 5) * 0.25) }
        let sound = try AudioClip(samples: [samples], sampleRate: 32_000)
        var encoder = EncoderSettings(encoding: .mp3)
        encoder.mp3Mode = .constant
        encoder.bitrate = 160_000
        try AudioFiles.write(sound, to: source, settings: encoder)
        let document = try SoundDocument(contentsOf: source, ofType: mp3)
        defer { document.close() }
        attachEditor(document)
        document.performTrackCommand(.addStereoTrack)
        let project = try #require(document.timelineSession?.project)
        if legacy { try TimelineArchive.write(project, to: archive) }
        else { try await document.save(to: archive, ofType: SoundDocument.projectType, for: .autosaveElsewhereOperation) }
        return project.duration
    }

    private func reopen(original: URL?) throws -> SoundDocument {
        let controller = try #require(NSDocumentController.shared as? AudioDocumentController)
        let result = try controller.makeDocument(for: original, withContentsOf: archive, ofType: SoundDocument.projectType)
        let document = try #require(result as? SoundDocument)
        attachEditor(document)
        return document
    }

    @Test(arguments: [false, true])
    func nativeFactoryKeepsAnAudioSaveDestinationAndEncoding(legacy: Bool) async throws {
        defer { cleanup() }
        let duration = try await saveRecovery(legacy: legacy)
        if !legacy {
            // The edited tracks and encoder choice survive loss of the original.
            try FileManager.default.removeItem(at: source)
        }
        let document = try reopen(original: source)
        defer { document.close() }
        #expect(document.timelineSession?.project.tracks.count == 2 && document.timelineSession?.duration == duration)
        #expect(document.fileType == mp3 && document.fileURL?.standardizedFileURL == source.standardizedFileURL)
        var reviewedMix = false
        document.mixSaveChoice = { _ in reviewedMix = true; return (.mix, false) }
        // Intercept the native write at replacement review so the restored MP3 destination and encoder
        // options can be checked without creating or replacing the original audio file.
        document.confirmAudioReplacement = { _, _, encoding, _, options, _ in
            #expect(encoding == .mp3 && options?.mp3Mode == .constant && options?.bitrate == 160_000)
            return false
        }
        try await document.save(to: source, ofType: mp3, for: .saveOperation)
        #expect(reviewedMix)
        let encoded = try AudioFiles.read(source)
        #expect(encoded.frameCount == duration && encoded.channelCount == 2)
        #expect(try EncoderSettings.source(at: source, clip: encoded).bitrate == 160_000)
    }

    @Test func recoveredTracksCanSaveAsAProjectAndThenAutosaveAsAProject() async throws {
        defer { cleanup() }
        _ = try await saveRecovery()
        let before = try Data(contentsOf: source)
        let document = try reopen(original: source)
        defer { document.close() }
        let destination = directory.appending(path: "Interview.auditproject")
        document.projectDestination = { _ in destination }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            document.chooseProjectDestination { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        #expect(document.fileType == SoundDocument.projectType && document.fileURL == destination)
        #expect(try TimelineArchive.read(from: destination).tracks.count == 2)
        #expect(try LayeredSoundRecovery.read(from: destination) == nil)
        let working = directory.appending(path: "Project Working Copy.auditproject")
        try await document.save(to: working, ofType: SoundDocument.projectType, for: .autosaveElsewhereOperation)
        #expect(try LayeredSoundRecovery.read(from: working) == nil)
        #expect(try Data(contentsOf: source) == before)
    }

    @Test func projectSaveCannotReplaceAnAudioFileOrRecreateItAsAPackage() async throws {
        defer { cleanup() }
        _ = try await saveRecovery()
        let original = try Data(contentsOf: source)
        let project = TimelineDocument()
        defer { project.close() }
        try project.read(from: archive, ofType: SoundDocument.projectType)
        await #expect(throws: TimelineFailure.self) {
            try await project.save(to: source, ofType: SoundDocument.projectType, for: .saveOperation)
        }
        #expect(try Data(contentsOf: source) == original)
        try FileManager.default.removeItem(at: source)
        await #expect(throws: TimelineFailure.self) {
            try await project.save(to: source, ofType: SoundDocument.projectType, for: .saveAsOperation)
        }
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }
}
