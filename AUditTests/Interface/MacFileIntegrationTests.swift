import AppIntents
import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct MacFileIntegrationTests {
    @Test func sharingUsesTheMarkedFramesAndSelectedChannel() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = try AudioClip(samples: [[0.25, 0.5, 0.75, 0.25], [0, -0.25, -0.5, 0]], sampleRate: 48_000)
        // The marked frames on the second channel carry negative values distinct from the first channel.
        // Reopening the shared file therefore checks both the time and channel criteria.
        let source = DocumentShareSource.audio(.waveform(audio, 1..<3, [1]), .marked, .init())
        let output = try await source.prepare(name: "Interview", settings: .init(encoding: .wave), in: root)
        #expect(output.lastPathComponent == "Interview Selection.wav")
        let saved = try AudioFiles.read(output)
        #expect(saved.channelCount == 1)
        #expect(saved.frameCount == 2)
        #expect(saved.interleaved(0..<2) == [-0.25, -0.5])
    }

    @Test func sharingAProjectCollectsTheCurrentClipsInAPortableArchive() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try project()
        let output = try await DocumentShareSource.project(original).prepare(name: "Interview", settings: .init(encoding: .wave), in: root)
        #expect(output.lastPathComponent == "Interview.zip")
        let extract = root.appending(path: "Extract", directoryHint: .isDirectory)
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", output.path, extract.path]
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        let reopened = try TimelineArchive.read(from: extract.appending(path: "Interview.auditproject"))
        #expect(reopened.tracks.map(\.name) == ["Narrator"])
        #expect(reopened.tracks.first?.regions.first?.start == 8)
        #expect(reopened.missingMedia.isEmpty)
    }

    @Test func finderInputsSurviveTheEndOfTheShortcutsFileHandoff() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "Interview.wav")
        let bytes = Data([1, 2, 3, 4])
        try bytes.write(to: source)
        let batch = try await FinderBatchInputs.stage([
            IntentFile(fileURL: source, type: .wav),
            IntentFile(data: Data([5]), filename: "Interview.wav", type: .wav)
        ])
        defer { try? FileManager.default.removeItem(at: batch.folder) }
        try FileManager.default.removeItem(at: source)
        #expect(batch.files.map(\.lastPathComponent) == ["Interview.wav", "Interview.wav"])
        #expect(batch.files[0] != batch.files[1])
        #expect(try Data(contentsOf: batch.files[0]) == bytes)
        #expect(try Data(contentsOf: batch.files[1]) == Data([5]))
    }

    @Test func quickLookReadsProjectMetadataAndFindsAMissingSourceWithoutOpeningAudio() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Interview.auditproject", directoryHint: .isDirectory)
        let project = try project()
        try TimelineArchive.write(project, to: url)
        let asset = try #require(project.assets.keys.first)
        // Remove the media after publishing a valid package while keeping the manifest. Quick Look should
        // still describe the project and report the missing source from metadata.
        try FileManager.default.removeItem(at: url.appending(path: "Media").appending(path: asset.uuidString).appendingPathExtension("caf"))
        let summary = try ProjectPreviewSummary.read(from: url, includeAudio: true)
        #expect(summary.title == "Interview")
        #expect(summary.sampleRate == 8_000)
        #expect(summary.frames == project.duration)
        #expect(summary.tracks.map(\.name) == ["Narrator"])
        #expect(summary.clipCount == 1)
        #expect(summary.missingMediaCount == 1)
        #expect(summary.listeningAudio == nil)
    }

    @Test func ordinaryProjectSaveIncludesAndRemovesTheOptInListeningExcerpt() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Interview.auditproject", directoryHint: .isDirectory)
        let original = try project()
        let doc = TimelineDocument()
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        doc.newProjectDefaults = defaults
        let session = TimelineSession(defaults: defaults, transport: SilentTimelinePlayback())
        session.load(original)
        doc.attach(session)
        defer { doc.close() }
        doc.fileType = SoundDocument.projectType

        defaults.set(true, forKey: ProjectListeningPreview.preferenceKey)
        try await save(doc, to: url, operation: .saveAsOperation)
        let summary = try ProjectPreviewSummary.read(from: url, includeAudio: true)
        let audio = try #require(summary.listeningAudio)
        #expect(ProjectPreviewPlayer(audio: audio).available)
        let clip = try AudioFiles.read(url.appending(path: ProjectPreviewSummary.listeningFilename))
        #expect(clip.channelCount == 2 && clip.sampleRate == 44_100)
        #expect(clip.frameCount == 8 * 44_100)
        #expect(try TimelineArchive.read(from: url).duration == original.duration)

        let recovery = root.appending(path: "Recovery.auditproject", directoryHint: .isDirectory)
        try await save(doc, to: recovery, operation: .autosaveElsewhereOperation)
        #expect(try ProjectPreviewSummary.read(from: recovery, includeAudio: true).listeningAudio == nil)
        #expect(try ProjectPreviewSummary.read(from: url, includeAudio: true).listeningAudio == audio)

        defaults.set(false, forKey: ProjectListeningPreview.preferenceKey)
        try await save(doc, to: url)
        #expect(try ProjectPreviewSummary.read(from: url, includeAudio: true).listeningAudio == nil)
    }

    @Test func renderQuickLookAndShareControlsOffscreen() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Interview with full track names.auditproject", directoryHint: .isDirectory)
        var project = try project()
        let asset = try #require(project.assets.keys.first)
        project.tracks.append(.init(name: "Background music", regions: [
            .init(asset: asset, name: "Opening", start: 500, source: 0..<22_000),
            .init(asset: asset, name: "Outro", start: 48_000, source: 0..<24_000)
        ]))
        let excerpt = try #require(await ProjectListeningPreview.render(project))
        try TimelineArchive.write(project, to: url, listeningPreview: excerpt)
        let summary = try ProjectPreviewSummary.read(from: url, includeAudio: true)
        let preview = NSWindow(contentViewController: ShortcutSurface.hosting(ProjectPreviewView(summary: summary,
                                                     player: ProjectPreviewPlayer(audio: summary.listeningAudio))))
        preview.isReleasedWhenClosed = false
        defer { preview.close() }
        let job = ToolWork()
        let source = DocumentShareSource.audio(.timeline(project, []), .project, .init())
        let sharing = NSWindow(contentViewController: ShortcutSurface.hosting(PrepareShareView(source: source, name: "Interview", job: job, close: {})))
        sharing.isReleasedWhenClosed = false
        defer { sharing.close() }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settingsController = SettingsWindowController(defaults: defaults)
        settingsController.navigation.show(.files)
        let settings = try #require(settingsController.window)
        defer { settings.close() }
        let finderReview = NSWindow(contentViewController: ShortcutSurface.hosting(
            FileProcessingView(merge: false, disc: false, profile: nil, job: ToolWork(), initialFiles: [
                folder.appending(path: "Interview.wav"), folder.appending(path: "Background music.flac")
            ])))
        finderReview.isReleasedWhenClosed = false
        defer { finderReview.close() }

        for (index, appearance) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
            preview.setContentSize(.init(width: index == 0 ? 340 : 540, height: index == 0 ? 260 : 440))
            sharing.setContentSize(.init(width: index == 0 ? 530 : 640, height: index == 0 ? 315 : 400))
            settings.setContentSize(.init(width: index == 0 ? 760 : 980, height: index == 0 ? 400 : 700))
            finderReview.setContentSize(.init(width: index == 0 ? 480 : 660, height: index == 0 ? 500 : 620))
            await Task.yield()
            try captureQualityWindow(preview, name: "quick-look-" + appearance.rawValue, appearance: appearance)
            try captureQualityWindow(sharing, name: "share-setup-" + appearance.rawValue, appearance: appearance)
            try captureQualityWindow(settings, name: "quick-look-settings-" + appearance.rawValue, appearance: appearance)
            try captureQualityWindow(finderReview, name: "finder-batch-" + appearance.rawValue, appearance: appearance)
        }

        job.outputs = [.init(text: "Interview.wav", file: url.appending(path: ProjectPreviewSummary.listeningFilename))]
        await Task.yield()
        try captureQualityWindow(sharing, name: "share-ready", appearance: .aqua)
        let results = NSWindow(contentViewController: ShortcutSurface.hosting(
            ToolResults(job: job, offersSharing: true).padding(16).background(Color(nsColor: .windowBackgroundColor))))
        results.isReleasedWhenClosed = false
        defer { results.close() }
        results.setContentSize(.init(width: 480, height: 100))
        try captureQualityWindow(results, name: "share-export-row", appearance: .darkAqua)

        let side = 128
        let bitmap = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        #expect(ProjectThumbnail.draw(summary, in: bitmap, size: .init(width: side, height: side)))
        let image = try #require(bitmap.makeImage())
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        if let output = ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] {
            try png.write(to: URL(filePath: output).appending(path: "project-thumbnail.png"))
        }
    }

    private func project() throws -> TimelineProject {
        let asset = UUID()
        let clip = try AudioClip(samples: [Array(repeating: 0.125, count: 8_000 * 10)], sampleRate: 8_000)
        let track = TimelineTrack(name: "Narrator",
                                  regions: [.init(asset: asset, name: "Take", start: 8, source: 0..<clip.frameCount)], format: .mono)
        return TimelineProject(sampleRate: 8_000, tracks: [track], assets: [asset: clip])
    }

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "AUdit-File-Test-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func save(_ document: TimelineDocument, to url: URL, operation: NSDocument.SaveOperationType = .saveOperation) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            document.save(to: url, ofType: SoundDocument.projectType, for: operation) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }
}

extension MacFileIntegrationTests {
    @Test func analysisRequiresAnExplicitShareChoiceAndTheOriginalAudio() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        var source = try project()
        let clip = try #require(source.assets.values.first)
        let caption = AudioLandmark(kind: .transcript, range: 15..<60, text: "Demo speech")
        let archive = try await AnalysisArchive.snapshot(.init(captions: [caption]), for: clip)
        source.attachedAnalysis = .init(track: source.tracks.first?.id, channel: 0, archive: archive)
        source.reviewVersions.append(.init("First edit", project: source))
        let package = root.appending(path: "audit-demo.auditproject")
        try TimelineArchive.write(source, to: package)
        let reopened = try TimelineArchive.read(from: package)
        let attachment = try #require(reopened.attachedAnalysis)
        let restored = try await attachment.archive.checked(for: clip)
        #expect(restored.captions == [caption])
        let other = try AudioClip(samples: [Array(repeating: 0.5, count: clip.frameCount)], sampleRate: 8000)
        await #expect(throws: ToolFailure.self) { _ = try await attachment.archive.checked(for: other) }

        for include in [false, true] {
            var choices = ProjectSharingOptions()
            choices.includeAnalysis = include
            choices.includePreview = include
            choices.includeReview = !include
            let url = try await DocumentShareSource.project(reopened)
                .prepare(name: "Interview", settings: .init(encoding: .wave), sharing: choices, in: root)
            let dest = root.appending(path: include ? "Private" : "Public")
            let unzip = Process()
            unzip.executableURL = URL(filePath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", url.path, dest.path]
            try unzip.run()
            unzip.waitUntilExit()
            try #require(unzip.terminationStatus == 0)
            let exported = dest.appending(path: "Interview.auditproject")
            let result = try TimelineArchive.read(from: exported)
            #expect((result.attachedAnalysis != nil) == include)
            #expect(result.reviewVersions.isEmpty == include)
            #expect(FileManager.default.fileExists(atPath: exported.appending(path: ProjectPreviewSummary.listeningFilename).path) == include)
            let data = try Data(contentsOf: exported.appending(path: ProjectPreviewSummary.manifestFilename))
            #expect((data.range(of: Data(caption.text.utf8)) != nil) == include)
        }

        let job = ToolWork()
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(
            PrepareShareView(source: .project(reopened), name: "Interview", job: job, close: {})))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 640, height: 516))
        window.contentView?.layoutSubtreeIfNeeded()
        await Task.yield()
        try captureQualityWindow(window, name: "project-sharing", appearance: .aqua)
        let controls = InterfaceShortcuts().controls(in: window)
        let toggle = try #require(controls.first { $0.target.title.contains("Include saved analysis") })
        try #require(toggle.perform())
        window.setContentSize(.init(width: 720, height: 590))
        try captureQualityWindow(window, name: "project-sharing-dark", appearance: .darkAqua)
    }
}

extension MacFileIntegrationTests {
    @Test func redactedArchiveStartsFromTheMixAndCarriesNoPrivateSourceOrLabels() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        var original = try project()
        original.projectCues = [.init(frame: 100, name: "Unpublished")]
        original.reviewVersions = [.init("Private revision", project: original)]
        original.preferences = Data("Private setup".utf8)
        let hidden = UUID()
        original.assets[hidden] = try AudioClip(samples: [[0.75, 0.75]], sampleRate: original.sampleRate)
        original.tracks.append(.init(name: "Muted remark", regions: [.init(asset: hidden, name: "Hidden", start: 0, source: 0..<2)], muted: true))
        let sharing = ProjectSharingOptions(includeReview: true, includeAnalysis: true, includeSettings: true, redacted: true)
        let output = try await DocumentShareSource.project(original).prepare(name: "Interview", settings: .init(encoding: .wave), sharing: sharing, in: root)
        #expect(output.lastPathComponent == "Mix.zip")
        let extract = root.appending(path: "Extract")
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", output.path, extract.path]
        try unzip.run()
        unzip.waitUntilExit()
        try #require(unzip.terminationStatus == 0)
        let result = try TimelineArchive.read(from: extract.appending(path: "Mix.auditproject"))
        #expect(result.tracks.map(\.name) == ["Mix"] && result.assets.count == 1)
        let rendered = try #require(result.assets.values.first)
        #expect(rendered.interleaved(0..<2).allSatisfy { $0 == 0 })
        #expect(result.preferences == nil && result.reviewVersions.isEmpty && result.projectCues.isEmpty)
        #expect(result.attachedAnalysis == nil && rendered.cuePoints.isEmpty)
        #expect(original.tracks.count == 2 && original.preferences != nil)
    }
}
