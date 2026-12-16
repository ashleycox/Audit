import AppKit
import Testing
@testable import AUdit

struct ProjectArchiveFailureTests {
    private let package = URL.temporaryDirectory.appending(path: UUID().uuidString + ".auditproject")
    private let asset = UUID()
    private let audio: AudioClip
    private let original: TimelineProject

    init() throws {
        audio = try AudioClip(samples: [[0.25, 0, -0.5]], sampleRate: 48_000)
        let region = TimelineRegion(asset: asset, name: "Voice", start: 1, source: 0..<3)
        original = TimelineProject(tracks: [TimelineTrack(name: "Interview", regions: [region])], assets: [asset: audio])
    }

    @Test func projectSaveNeverReplacesAnUnrelatedDirectory() throws {
        defer { try? FileManager.default.removeItem(at: package) }
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        let notes = package.appending(path: "Notes.txt")
        let previous = Data("Keep this folder".utf8)
        try previous.write(to: notes)
        #expect(throws: (any Error).self) { try TimelineArchive.write(original, to: package) }
        #expect(try Data(contentsOf: notes) == previous)
    }

    @Test func rejectOutOfBoundsMarkerBeforeReplacingGoodProject() throws {
        defer { try? FileManager.default.removeItem(at: package) }
        try TimelineArchive.write(original, to: package)
        var changed = original
        changed.projectCues = [.init(frame: changed.duration + 1, name: "Outside")]
        #expect(throws: TimelineFailure.self) { try TimelineArchive.write(changed, to: package) }
        let recovered = try TimelineArchive.read(from: package)
        #expect(recovered.projectCues.isEmpty)
        #expect(recovered.assets[asset]?.interleaved(0..<3) == audio.interleaved(0..<3))
    }

    @Test func inconsistentRackOriginalCannotInvalidateTheLastSavedProject() throws {
        defer { try? FileManager.default.removeItem(at: package) }
        try TimelineArchive.write(original, to: package)
        var changed = original
        changed.assets[asset]?.rack = RackSnapshot(plan: RackPlan(), dry: audio.sliced(0..<1))
        #expect(throws: AudioEditError.self) { try TimelineArchive.write(changed, to: package) }
        let restored = try TimelineArchive.read(from: package)
        #expect(restored.missingMedia.isEmpty && restored.assets[asset]?.rack == nil)
        #expect(restored.assets[asset]?.interleaved(0..<3) == audio.interleaved(0..<3))
    }

    @Test func invalidLayeredSoundManifestCannotReplaceAnEarlierAutosave() throws {
        defer { try? FileManager.default.removeItem(at: package) }
        let saved = LayeredSoundRecovery(documentType: "com.microsoft.waveform-audio", encoder: nil)
        try TimelineArchive.write(original, to: package, soundRecovery: saved)
        let invalid = LayeredSoundRecovery(documentType: "unsupported", encoder: nil)
        #expect(throws: CocoaError.self) { try TimelineArchive.write(original, to: package, soundRecovery: invalid) }
        #expect(try LayeredSoundRecovery.read(from: package)?.documentType == saved.documentType)
        #expect(try TimelineArchive.read(from: package).assets[asset]?.interleaved(0..<3) == audio.interleaved(0..<3))
    }

    @Test(arguments: [false, true])
    func linkedMediaCannotSilentlyReplaceAMissingRecording(linkDirectory: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: package) }
        try TimelineArchive.write(original, to: package)
        let directory = package.appending(path: "Media")
        let name = asset.uuidString + ".caf"
        let item = linkDirectory ? directory : directory.appending(path: name)
        let backup = URL.temporaryDirectory.appending(path: UUID().uuidString + (linkDirectory ? "" : ".caf"))
        try FileManager.default.moveItem(at: item, to: backup)
        defer { try? FileManager.default.removeItem(at: backup) }
        try FileManager.default.createSymbolicLink(at: item, withDestinationURL: backup)
        let unresolved = try TimelineArchive.read(from: package)
        #expect(unresolved.missingMedia[asset] != nil && unresolved.assets[asset] == nil)
        #expect(throws: TimelineFailure.self) { try TimelineArchive.write(unresolved, to: package) }
        // A source chosen explicitly during relinking still works.
        let source = linkDirectory ? backup.appending(path: name) : backup
        let restored = try await TimelineArchive.relink(asset, in: unresolved, to: source)
        try TimelineArchive.write(restored, to: package)
        let reread = try TimelineArchive.read(from: package)
        #expect(reread.assets[asset]?.interleaved(0..<3) == audio.interleaved(0..<3))
        #expect(try AudioFiles.read(source).interleaved(0..<3) == audio.interleaved(0..<3))
    }
}

extension ProjectArchiveFailureTests {
    @Test func coincidentalProjectFilenameCannotAuthoriseReplacingAnUnrelatedFolder() throws {
        defer { try? FileManager.default.removeItem(at: package) }
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        let index = package.appending(path: "Project.json")
        let originalIndex = Data(#"{"version":1,"title":"Another application"}"#.utf8)
        try originalIndex.write(to: index)
        #expect(throws: (any Error).self) { try TimelineArchive.write(original, to: package) }
        #expect(try Data(contentsOf: index) == originalIndex)
    }

    @Test func aManifestEditDuringStagingLeavesTheNewerProjectIntact() throws {
        defer { try? FileManager.default.removeItem(at: package) }
        try TimelineArchive.write(original, to: package)
        let target = try TimelineArchive.checkPackageDestination(package)
        let stage = URL.temporaryDirectory.appending(path: UUID().uuidString + ".auditproject")
        defer { try? FileManager.default.removeItem(at: stage) }
        try TimelineArchive.write(original, to: stage)
        let index = package.appending(path: "Project.json")
        // Change the contents in place so the package directory itself
        // keeps its identity and modification time.
        var fields = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any])
        fields["masterGainDB"] = -6.0
        try JSONSerialization.data(withJSONObject: fields).write(to: index)
        #expect(throws: (any Error).self) { try target.publish(stage) }
        let preserved = try TimelineArchive.read(from: package)
        #expect(preserved.masterGainDB == -6 && preserved.assets[asset]?.frameCount == 3)
    }
}

extension ProjectArchiveFailureTests {
    @MainActor @Test(arguments: [false, true])
    func savingAProjectCopyChecksTheSelectedFolderAndAllowsARetry(layered: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: package) }
        try TimelineArchive.write(original, to: package)
        let document: NSDocument = layered ? SoundDocument() : TimelineDocument()
        defer { document.close() }
        try document.read(from: package, ofType: SoundDocument.projectType)
        document.fileURL = package
        document.fileType = SoundDocument.projectType
        let destination = URL.temporaryDirectory.appending(path: UUID().uuidString + ".auditproject")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: destination) }
        let unrelated = destination.appending(path: "Project.json")
        let data = Data(#"{"name":"Other work"}"#.utf8)
        try data.write(to: unrelated)
        await #expect(throws: (any Error).self) {
            try await document.save(to: destination, ofType: SoundDocument.projectType, for: .saveToOperation)
        }
        #expect(try Data(contentsOf: unrelated) == data)
        try FileManager.default.removeItem(at: destination)
        try await document.save(to: destination, ofType: SoundDocument.projectType, for: .saveToOperation)
        #expect(document.fileURL == package)
        #expect(try TimelineArchive.read(from: destination).assets[asset]?.interleaved(0..<3) == audio.interleaved(0..<3))
    }

    @MainActor @Test(arguments: [NSDocument.SaveOperationType.saveAsOperation, .saveToOperation, .saveOperation])
    func projectSaveChecksTheChosenPathAfterWritingAnAppKitStage(_ operation: NSDocument.SaveOperationType) throws {
        defer { try? FileManager.default.removeItem(at: package) }
        let stage = URL.temporaryDirectory.appending(path: UUID().uuidString + ".auditproject")
        defer { try? FileManager.default.removeItem(at: stage) }
        let writer = ProjectPreviewSave()
        writer.begin(at: try TimelineArchive.checkPackageDestination(package))
        defer { writer.finish() }
        var incoming = original
        incoming.tracks[0].name = "Another edit"
        #expect(throws: (any Error).self) {
            try writer.write(operation, to: stage) {
                try TimelineArchive.write(original, to: stage)
                try TimelineArchive.write(incoming, to: package)
            }
        }
        #expect(try TimelineArchive.read(from: package).tracks.first?.name == "Another edit")
        #expect(try TimelineArchive.read(from: stage).tracks.first?.name == "Interview")
    }
}
