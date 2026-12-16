import AudioToolbox
import Foundation
import Testing
@testable import AUdit

struct MultipleExportTests {
    private func fixture() throws -> TimelineProject {
        let clip = try AudioClip(samples: [[0.25, 0.5]], sampleRate: 48_000)
        let asset = UUID()
        let region = TimelineRegion(asset: asset, name: "Take", start: 1, source: 0..<2)
        var mutedRegion = region
        mutedRegion.id = UUID()
        var musicRegion = region
        musicRegion.id = UUID()
        return TimelineProject(tracks: [
            TimelineTrack(name: "Voice/A", regions: [region], format: .mono),
            TimelineTrack(name: "Voice:A", regions: [mutedRegion], muted: true, format: .mono),
            TimelineTrack(name: "Music", regions: [musicRegion], format: .mono)
        ], assets: [asset: clip])
    }

    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    @Test func stemsExpandNestedTokensAndDisambiguateDuplicateTrackNames() throws {
        let project = try fixture(), source = ExportSource.timeline(project, Set(project.tracks.prefix(2).map(\.id)))
        // AAC and ALAC share an extension. The format directories distinguish them while the duplicate track
        // names still need independent numbering in each directory.
        let plan = try ExportPlan(source: source, scope: .stems, documentName: "Show", pattern: "{project_name}/{format}/{track_name}",
                                  settings: [.init(encoding: .aac), .init(encoding: .alac)])
        #expect(plan.files.map(\.relativePath) == ["Show/AAC/Voice-A.m4a", "Show/ALAC/Voice-A.m4a",
                                                  "Show/AAC/Voice-A (2).m4a", "Show/ALAC/Voice-A (2).m4a"])
    }

    @Test(arguments: ["../escape", "/absolute", "{unknown}", "folder//file", "~/.hidden", "broken{format", "."])
    func unsafeOrInvalidTemplateCannotStartAnExport(pattern: String) throws {
        let project = try fixture()
        #expect(throws: ToolFailure.self) {
            try ExportPlan(source: .timeline(project, []), scope: .project, documentName: "Show", pattern: pattern,
                           settings: [.init(encoding: .wave)])
        }
    }

    @Test func selectedMixHonoursMuteAndMasterWhileStemsIncludeMutedAudioBeforeMaster() async throws {
        var project = try fixture()
        project.masterGainDB = -6.020599913279624
        let source = ExportSource.timeline(project, Set(project.tracks.prefix(2).map(\.id)))
        func item(_ scope: ExportScope, index: Int = 0) throws -> ExportSource.Item {
            try source.items(scope: scope, documentName: "Show")[index]
        }
        let projectMix = try await source.render(item(.project), scope: .project, unavailable: [])
        let selection = try await source.render(item(.selectedMix), scope: .selectedMix, unavailable: [])
        let stem = try await source.render(item(.stems, index: 1), scope: .stems, unavailable: [])
        #expect(projectMix.samples(channel: 0, in: 0..<3) == [0, 0.25, 0.5])
        #expect(selection.samples(channel: 0, in: 0..<3) == [0, 0.125, 0.25])
        #expect(stem.channelCount == 1)
        #expect(stem.samples(channel: 0, in: 0..<3) == [0, 0.25, 0.5])
    }

    @Test func markedWaveformWritesEachCheckedFormatWithItsOwnSettingsAndPreservesExistingFiles() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let existing = folder.appending(path: "WAV")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: false)
        let first = existing.appending(path: "clip.wav")
        try Data([1, 2, 3]).write(to: first)
        let clip = try AudioClip(samples: [[0, 0, 0], [0.125, -0.25, 0.5]], sampleRate: 48_000)
        let plan = try ExportPlan(source: .waveform(clip, 1..<3, [1]), scope: .marked, documentName: "clip",
                                  pattern: "{format}/{project_name}", settings: [
                                    .init(encoding: .wave, sampleType: .int16), .init(encoding: .aiff, channels: 2, sampleType: .int24)
                                  ])
        let urls = try await ExportWriter.write(plan, to: folder)
        #expect(urls.map(\.lastPathComponent) == ["clip (2).wav", "clip.aiff"])
        #expect(try Data(contentsOf: first) == Data([1, 2, 3]))
        let wave = try AudioFiles.read(urls[0]), aiff = try AudioFiles.read(urls[1])
        #expect(wave.sourceFormat?.bits == 16 && wave.channelCount == 1)
        #expect(aiff.sourceFormat?.bits == 24 && aiff.channelCount == 2)
        #expect(wave.samples(channel: 0, in: 0..<2) == [-0.25, 0.5])
        #expect(aiff.samples(channel: 1, in: 0..<2) == [-0.25, 0.5])
    }

    @Test func aSymlinkInALaterOutputRollsBackFilesAndNewFolders() async throws {
        let folder = try directory(), elsewhere = try directory()
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: elsewhere) }
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "AIFF"), withDestinationURL: elsewhere)
        let clip = try AudioClip(samples: [[0.2]], sampleRate: 48_000)
        let plan = try ExportPlan(source: .waveform(clip, 0..<1, [0]), scope: .sound, documentName: "Sound",
                                  pattern: "{format}/{track_name}", settings: [.init(encoding: .wave), .init(encoding: .aiff)])
        await #expect(throws: ToolFailure.self) { try await ExportWriter.write(plan, to: folder) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["AIFF"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    @Test func reviewAndPublishedPathsAccountForExistingFilesAndSharedExtensions() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try AudioClip(samples: [[Float](repeating: 0.25, count: 4096)], sampleRate: 48_000)
        let plan = try ExportPlan(source: .waveform(source, 0..<1, [0]), scope: .sound, documentName: "Voice", pattern: "{track_name}",
                                  settings: [.init(encoding: .aac), .init(encoding: .alac)])
        let existing = folder.appending(path: "Voice.m4a")
        try Data([8]).write(to: existing)
        let review = try await ExportReview.inspect(plan, folder: folder, collision: .number)
        #expect(review.rows.map(\.relativePath) == ["Voice (2).m4a", "Voice (3).m4a"])
        let written = try await ExportWriter.writeReviewed(plan, to: folder, collision: .number, expected: review.directoryID)
        #expect(written.map(\.url) == review.rows.map(\.url))
        #expect(try Data(contentsOf: existing) == Data([8]))
    }

    @Test(arguments: [ExportCollision.skip, .stop])
    func aConflictAppearingDuringEncodingUsesTheReviewedPolicy(policy: ExportCollision) async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try AudioClip(samples: [[0.25]], sampleRate: 48_000)
        let plan = try ExportPlan(source: .waveform(clip, 0..<1, [0]), scope: .sound, documentName: "Take", pattern: "{track_name}",
                                  settings: [.init(encoding: .wave), .init(encoding: .aiff)])
        let existing = folder.appending(path: "Take.aiff")
        let review = try await ExportReview.inspect(plan, folder: folder, collision: policy)
        #expect(review.readyCount == 2)
        do {
            let results = try await ExportWriter.writeReviewed(plan, to: folder, collision: policy, expected: review.directoryID) { index, _ in
                if index == 1 {
                    do { try Data([9]).write(to: existing) } catch { Issue.record(error) }
                }
            }
            #expect(policy == .skip && results.map(\.skipped) == [false, true])
        } catch {
            #expect(policy == .stop && error.localizedDescription.contains("Take.aiff"))
        }
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "Take.wav").path) == (policy == .skip))
        #expect(try Data(contentsOf: existing) == Data([9]))
    }

    @Test func reviewIdentifiesAMultichannelMP3BeforeWritingOtherFormats() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try AudioClip(samples: [[0], [0.25], [0.5]], sampleRate: 48_000)
        let source = ExportSource.waveform(clip, 0..<1, [0, 1])
        func plan(_ interval: ExportInterval) throws -> ExportPlan {
            try ExportPlan(source: source, scope: .sound, documentName: "Take", pattern: "{track_name}",
                           settings: [.init(encoding: .wave), .init(encoding: .mp3)], interval: interval)
        }
        let whole = try plan(.init())
        let review = try await ExportReview.inspect(whole, folder: folder, collision: .number)
        #expect(!review.canWrite && review.rows.map(\.status) == [.ready, .incompatible])
        #expect(review.summary(for: whole).contains("MP3 requires mono or stereo"))
        await #expect(throws: ToolFailure.self) { try await ExportWriter.write(whole, to: folder) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        let brackets = try await ExportReview.inspect(plan(.init(time: .brackets)), folder: folder, collision: .number)
        #expect(brackets.canWrite)
    }

    @Test func reviewReportsIntegerPrecisionForALosslessEncoderWithFloatingPointInput() throws {
        var audio = try AudioClip(samples: [[0.25]], sampleRate: 48_000)
        audio.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 32, floatingPoint: true,
                                   metadata: [:], channelLayout: nil)
        let plan = try ExportPlan(source: .waveform(audio, 0..<1, [0]), scope: .sound, documentName: "Take", pattern: "{track_name}",
                                  settings: [.init(encoding: .wave), .init(encoding: .flac), .init(encoding: .alac)])
        // An accurate review must disclose integer conversion for formats that cannot store the source's
        // floating-point representation. The WAVE item provides the unchanged float case.
        let descriptions = plan.files.map { plan.settingsDescription(for: $0) }
        #expect(descriptions[0].contains("32-bit float"))
        #expect(descriptions[1].contains("32-bit integer") && descriptions[2].contains("32-bit integer"))
    }

    @Test func aSelectedTrackWithAllMediaCanExportWhenAnotherTrackIsOffline() async throws {
        var project = try fixture()
        let offline = UUID()
        project.tracks[2].regions[0].asset = offline
        project.missingMedia[offline] = .init(frames: 2, channels: 1)
        project.tracks.append(.init(name: "New empty track"))
        let ids = Set([project.tracks[0].id, project.tracks[3].id])
        let source = ExportSource.timeline(project, ids, selection: 2..<3)
        for scope: ExportScope in [.stems, .selectedMix] {
            let plan = try ExportPlan(source: source, scope: scope, documentName: "Show", pattern: "{track_name}",
                                      settings: [.init(encoding: .wave)], interval: .init(time: .brackets))
            let output = try await source.render(plan.items[0], scope: scope, unavailable: [])
            #expect(output.samples(channel: 0, in: 0..<output.frameCount) == [0.5])
            #expect(plan.files.count == 1 && output.frameCount == 1)
        }
        #expect(throws: ToolFailure.self) {
            try ExportPlan(source: source, scope: .project, documentName: "Show", pattern: "{track_name}", settings: [.init(encoding: .wave)])
        }
    }

    @MainActor @Test func aDryRangeIgnoresOfflineRegionsOnEitherSideAndKeepsEffectDependencies() async throws {
        let healthy = UUID(), missing = UUID()
        var audio = try AudioClip(samples: [[0.25, 0.5]], sampleRate: 48_000)
        audio.cuePoints = [.init(frame: 0, name: "Start"), .init(frame: 2, name: "Finish")]
        let track = TimelineTrack(name: "Narrator", regions: [
            .init(asset: missing, name: "Earlier", start: 0, source: 0..<1),
            .init(asset: healthy, name: "Online", start: 1, source: 0..<2),
            .init(asset: missing, name: "Later", start: 3, source: 0..<1)
        ])
        var project = TimelineProject(tracks: [track], assets: [healthy: audio])
        project.missingMedia[missing] = .init(frames: 1, channels: 1)
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let session = TimelineSession(speech: EditorSpeech(defaults: defaults, post: { _, _ in }), defaults: defaults)
        session.load(project)
        #expect(session.canPerform(.exportSound) && session.canPerform(.exportTracks))
        #expect(session.perform(.setSelection) && session.navigationDialog == .selection)
        #expect(!session.canPerform(.deleteSelection))
        func export(_ project: TimelineProject, interval: ExportInterval, scope: ExportScope) throws -> ExportPlan {
            try ExportPlan(source: .timeline(project, [track.id], selection: 1..<3), scope: scope, documentName: "Session",
                           pattern: "{track_name}", settings: [.init(encoding: .wave)], interval: interval)
        }
        for scope: ExportScope in [.project, .stems, .selectedMix] {
            for interval in [ExportInterval(time: .brackets), .init(time: .cues, firstCue: 1, lastCue: 3)] {
                let plan = try export(project, interval: interval, scope: scope)
                let clip = try await plan.source.render(plan.items[0], scope: scope, unavailable: [])
                #expect(clip.samples(channel: 0, in: 0..<2) == [0.25, 0.5])
            }
        }
        #expect(throws: ToolFailure.self) { try export(project, interval: .init(time: .cues, eachInterval: true), scope: .stems) }
        project.tracks[0].storedDepth = 0.5
        #expect(throws: ToolFailure.self) { try export(project, interval: .init(time: .brackets), scope: .project) }
        project.tracks[0].regions.removeFirst()
        #expect(try export(project, interval: .init(time: .brackets), scope: .project).files.count == 1)
        project.masterInserts = [.init(descriptor: .init(name: "Look-ahead", manufacturer: "Test"))]
        #expect(throws: ToolFailure.self) { try export(project, interval: .init(time: .brackets), scope: .project) }
        project.masterInserts[0].bypassed = true
        #expect(try export(project, interval: .init(time: .brackets), scope: .project).files.count == 1)
    }

    @Test func commonStemEndAndCueIntervalsUseExactProjectFrames() async throws {
        var project = try fixture()
        let asset = try #require(project.assets.keys.first)
        project.assets[asset]?.cuePoints = [.init(frame: 1, name: "Verse")]
        project.tracks[2].retainedEnd = 7
        let source = ExportSource.timeline(project, [project.tracks[0].id], selection: 2..<5)
        func audio(_ choice: ExportInterval) async throws -> AudioClip {
            let items = try source.items(scope: .stems, documentName: "Show", interval: choice)
            return try await source.render(items[0], scope: .stems, unavailable: [])
        }
        #expect(try await audio(.init()).frameCount == 3)
        let padded = try await audio(.init(padStems: true))
        #expect(padded.samples(channel: 0, in: 0..<7) == [0, 0.25, 0.5, 0, 0, 0, 0])
        let interval = try await audio(.init(time: .cues, firstCue: 2, lastCue: 7))
        #expect(interval.samples(channel: 0, in: 0..<5) == [0.5, 0, 0, 0, 0])
        let sections = try ExportPlan(source: source, scope: .stems, documentName: "Show", pattern: "{cue_number}/{cue_name}",
                                      settings: [.init(encoding: .wave)], interval: .init(time: .cues, eachInterval: true))
        #expect(sections.files.map(\.relativePath) == ["1/Beginning.wav", "2/Verse.wav"])
        let markers = try ExportPlan(source: source, scope: .stems, documentName: "Show", pattern: "{marker_number}/{marker_name}",
                                     settings: [.init(encoding: .wave)], interval: .init(time: .cues, eachInterval: true))
        #expect(markers.files.map(\.relativePath) == sections.files.map(\.relativePath))
    }

    @Test func savedBatchRecipeUsesItsEncoderOptionsInCommandLineExports() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let recipe = folder.appending(path: "convert.json")
        let input = folder.appending(path: "take.wav")
        let clip = try AudioClip(samples: [[0.125, 0.25]], sampleRate: 48_000)
        try AudioFiles.write(clip, to: input, encoding: .wave)
        let options = EncoderSettings(encoding: .aiff, sampleType: .int16)
        try await BatchRecipe(encoding: .aiff, steps: [], settings: options).write(recipe)
        let status = await SoundBatchCommandLine.run(["--recipe", recipe.path, "--output", folder.path, input.path], report: { _ in })
        #expect(status == 0)
        let output = try AudioFiles.read(folder.appending(path: "take.aiff"))
        #expect(output.frameCount == 2 && output.sourceFormat?.bits == 16)
    }

    @Test func simultaneousExportsToTheSameFolderKeepBothAudioFiles() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        func plan(_ sample: Float) throws -> ExportPlan {
            let clip = try AudioClip(samples: [[sample]], sampleRate: 48_000)
            return try ExportPlan(source: .waveform(clip, 0..<1, [0]), scope: .sound, documentName: "Take",
                                  pattern: "Deliveries/{project_name}", settings: [.init(encoding: .wave)])
        }
        let left = try plan(0.25), right = try plan(0.5)
        async let first = ExportWriter.write(left, to: folder)
        async let second = ExportWriter.write(right, to: folder)
        let (a, b) = try await (first, second)
        #expect(a[0] != b[0])
        #expect(try AudioFiles.read(a[0]).interleaved(0..<1) == [0.25])
        #expect(try AudioFiles.read(b[0]).interleaved(0..<1) == [0.5])
    }

    @Test func duplicateStemsContinueNumberingWhenTheOriginalNameIsTaken() async throws {
        let project = try fixture()
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = folder.appending(path: "Voice-A.wav")
        try Data([9]).write(to: original)
        let plan = try ExportPlan(source: .timeline(project, Set(project.tracks.prefix(2).map(\.id))),
                                  scope: .stems, documentName: "Show", pattern: "{track_name}", settings: [.init(encoding: .wave)])
        let urls = try await ExportWriter.write(plan, to: folder)
        #expect(urls.map(\.lastPathComponent) == ["Voice-A (2).wav", "Voice-A (3).wav"])
        #expect(try Data(contentsOf: original) == Data([9]))
    }

    @Test func changingTheChosenFolderLinkDuringEncodingKeepsBothTargetsUntouched() async throws {
        let workspace = try directory(), first = try directory(), second = try directory()
        defer {
            for url in [workspace, first, second] { try? FileManager.default.removeItem(at: url) }
        }
        let link = workspace.appending(path: "Output")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: first)
        let clip = try AudioClip(samples: [[0.125]], sampleRate: 48_000)
        let plan = try ExportPlan(source: .waveform(clip, 0..<1, [0]), scope: .sound, documentName: "Take",
                                  pattern: "{track_name}", settings: [.init(encoding: .wave)])
        let review = try await ExportReview.inspect(plan, folder: link, collision: .number)
        #expect(review.rows[0].url == link.appending(path: "Take.wav"))
        await #expect(throws: ToolFailure.self) {
            try await ExportWriter.writeReviewed(plan, to: link, collision: .number, expected: review.directoryID) { _, _ in
                do {
                    try FileManager.default.removeItem(at: link)
                    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: second)
                } catch { Issue.record(error) }
            }
        }
        for folder in [first, second] { #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty) }
        let output = try await ExportWriter.write(plan, to: link)
        #expect(output == [link.appending(path: "Take.wav")])
        #expect(try AudioFiles.read(second.appending(path: "Take.wav")).interleaved(0..<1) == [0.125])
    }

    @Test func movingTheOutputDirectoryDuringExportPreservesItsReplacement() async throws {
        let workspace = try directory()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let output = workspace.appending(path: "Output", directoryHint: .isDirectory)
        let moved = workspace.appending(path: "Archive", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let clip = try AudioClip(samples: [[0.25]], sampleRate: 48_000)
        let plan = try ExportPlan(source: .waveform(clip, 0..<1, [0]), scope: .sound, documentName: "Cut",
                                  pattern: "{format}/{track_name}", settings: [.init(encoding: .wave), .init(encoding: .aiff)])
        await #expect(throws: ToolFailure.self) {
            try await ExportWriter.write(plan, to: output) { index, _ in
                // Change the directory after the first export step begins. The replacement at the original path
                // belongs to another operation and must survive any export cleanup.
                guard index == 1 else { return }
                do {
                    try FileManager.default.moveItem(at: output, to: moved)
                    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
                    try Data([7]).write(to: output.appending(path: "Keep"))
                } catch { Issue.record(error) }
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: moved.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path) == ["Keep"])
        #expect(try Data(contentsOf: output.appending(path: "Keep")) == Data([7]))
    }

    @Test func cancellationAfterEncodingOneFileLeavesDirectoryUntouched() async throws {
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try AudioClip(samples: [[0.2]], sampleRate: 48_000)
        let plan = try ExportPlan(source: .waveform(clip, 0..<1, [0]), scope: .sound, documentName: "Cut",
                                  pattern: "{format}/{track_name}", settings: [.init(encoding: .wave), .init(encoding: .aiff)])
        let task = Task {
            try await ExportWriter.write(plan, to: folder) { index, _ in
                if index == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}

extension MultipleExportTests {
    private func replacementPlan() throws -> ExportPlan {
        let clip = try AudioClip(samples: [[0.25, 0.5]], sampleRate: 48_000)
        return try ExportPlan(source: .waveform(clip, 0..<2, [0]), scope: .sound, documentName: "Take",
                              pattern: "{track_name}", settings: [.init(encoding: .wave), .init(encoding: .aiff)])
    }

    @Test func replacingRequiresFreshConsentForTheReviewedFile() async throws {
        let plan = try replacementPlan()
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let existing = folder.appending(path: "Take.wav")
        try Data([9]).write(to: existing)
        let review = try await ExportReview.inspect(plan, folder: folder, collision: .replace)
        #expect(review.rows.map(\.status) == [.replacing, .ready])
        await #expect(throws: ToolFailure.self) {
            try await ExportWriter.writeReviewed(plan, to: folder, collision: .replace, expected: review.directoryID)
        }
        #expect(try Data(contentsOf: existing) == Data([9]))
        try Data([5, 6]).write(to: existing)
        await #expect(throws: ToolFailure.self) {
            try await ExportWriter.writeReviewed(plan, to: folder, collision: .replace,
                                                 expected: review.directoryID, approved: review.replacements)
        }
        #expect(try Data(contentsOf: existing) == Data([5, 6]))
        let fresh = try await ExportReview.inspect(plan, folder: folder, collision: .replace)
        let written = try await ExportWriter.writeReviewed(plan, to: folder, collision: .replace,
                                                            expected: fresh.directoryID, approved: fresh.replacements)
        #expect(written.map(\.url) == fresh.rows.map(\.url))
        #expect(try AudioFiles.read(existing).interleaved(0..<2) == [0.25, 0.5])
    }

    @Test func replacementRollsBackIfAnotherOutputAppearsDuringRendering() async throws {
        let plan = try replacementPlan()
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appending(path: "Take.wav"), last = folder.appending(path: "Take.aiff")
        try Data([1]).write(to: first)
        let review = try await ExportReview.inspect(plan, folder: folder, collision: .replace)
        await #expect(throws: ToolFailure.self) {
            try await ExportWriter.writeReviewed(plan, to: folder, collision: .replace,
                                                 expected: review.directoryID, approved: review.replacements) { index, _ in
                if index == 1 {
                    do { try Data([2]).write(to: last) }
                    catch { Issue.record(error) }
                }
            }
        }
        #expect(try Data(contentsOf: first) == Data([1]))
        #expect(try Data(contentsOf: last) == Data([2]))
    }

    @Test func replacementCannotFollowLinksOrOverwriteOtherOutputs() async throws {
        let project = try fixture()
        let plan = try ExportPlan(source: .timeline(project, Set(project.tracks.map(\.id))), scope: .stems,
                                  documentName: "Show", pattern: "{track_name}", settings: [.init(encoding: .wave)])
        let folder = try directory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createSymbolicLink(at: folder.appending(path: "Music.wav"),
                                                   withDestinationURL: folder.appending(path: "Voice-A.wav"))
        let review = try await ExportReview.inspect(plan, folder: folder, collision: .replace)
        #expect(!review.canWrite && review.replacements.isEmpty)
        #expect(review.rows.map(\.status) == [.ready, .blocked, .blocked])
    }
}

extension MultipleExportTests {
    @MainActor @Test func projectTransfersOnlyReusableExportRules() async throws {
        let domain = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: domain))
        defer { app.removePersistentDomain(forName: domain) }
        let first = ProjectPreferences(application: app, suite: domain)
        let second = ProjectPreferences(application: app, suite: domain)
        let project = try fixture()
        let oldFolder = try directory(), localFolder = try directory()
        defer {
            try? FileManager.default.removeItem(at: oldFolder)
            try? FileManager.default.removeItem(at: localFolder)
        }
        let original = MultipleExportOptions(source: .timeline(project, [project.tracks[0].id], selection: 0..<2),
                                            name: "Old", initial: .stems, folder: oldFolder, defaults: first.defaults)
        defer { original.close() }
        original.selected = [.flac, .aiff]
        original.settings[.flac]?.sampleType = .int16
        original.settings[.flac]?.dither = true
        original.interval.time = .brackets
        original.pattern = "{project_name}/{track_name}/{format}"
        original.collision = .replace
        let setup = try ExportSetup(name: "Speech", options: original, verification: .automatic)
        let stored = try ExportSetup.encoded([setup])
        first.defaults.set(stored, forKey: ExportSetup.key)
        let record = String(decoding: stored, as: UTF8.self)
        #expect(!record.contains(oldFolder.lastPathComponent) && !record.contains(project.tracks[0].id.uuidString))
        let data = try ProjectSettingTransfer.capture(first, panes: [.files])
        let local = try ExportSetup(name: "Music", options: original, verification: .always)
        second.defaults.set(try ExportSetup.encoded([local]), forKey: ExportSetup.key)
        try ProjectSettingTransfer.apply(data, to: second, panes: [.files], replacing: false)
        let result = try ExportSetup.decode(second.defaults.data(forKey: ExportSetup.key) ?? Data())
        #expect(result == [local, setup])
        #expect(app.data(forKey: ExportSetup.key) == nil)

        var newProject = try fixture()
        newProject.tracks[1].name = "Reader"
        let draft = MultipleExportOptions(source: .timeline(newProject, [newProject.tracks[1].id], selection: 1..<3),
                                          name: "Book", initial: .project, folder: localFolder, defaults: second.defaults)
        defer { draft.close() }
        draft.saveDeliverySpecification(.init(channels: 2), for: .aiff)
        let loaded = try #require(result.last)
        try draft.apply(loaded)
        await draft.waitForReview()
        #expect(draft.folder == localFolder && draft.collision == .replace && draft.verifyExportedFiles)
        #expect(draft.settings[.flac]?.sampleType == .int16 && draft.settings[.flac]?.dither == true)
        #expect(draft.selected == [.flac, .aiff] && draft.scope == .stems)
        #expect(try draft.plan.get().items.map(\.range) == [1..<3])
        #expect(Set(draft.review?.rows.map(\.relativePath) ?? []) == ["Book/Reader/FLAC.flac", "Book/Reader/AIFF.aiff"])
    }

    @MainActor @Test func setupFollowsMarkerOrderAndRejectsMissingBoundariesWithoutChangingTheDraft() throws {
        let domain = UUID().uuidString
        let app = try #require(UserDefaults(suiteName: domain))
        defer { app.removePersistentDomain(forName: domain) }
        func make(_ frames: [Int]) throws -> MultipleExportOptions {
            var clip = try AudioClip.silence(frames: 100, sampleRate: 48_000, channels: 1)
            clip.cuePoints = frames.map { .init(frame: $0, name: "Marker \($0)") }
            return MultipleExportOptions(source: .waveform(clip, 0..<0, [0]), name: "Voice",
                                         initial: .sound, folder: nil, defaults: app)
        }
        let old = try make([20, 40, 60]), revised = try make([15, 35, 80]), short = try make([12])
        defer { old.close(); revised.close(); short.close() }
        old.interval = .init(time: .cues, firstCue: 40, lastCue: 60)
        let setup = try ExportSetup(name: "Second verse", options: old, verification: .never)
        try revised.apply(setup)
        #expect(try revised.plan.get().items.first?.range == 35..<80)
        #expect(throws: ToolFailure.self) { try short.apply(setup) }
        #expect(short.interval.time == .entire)
        #expect(throws: (any Error).self) { try ExportSetup.encoded([setup, setup]) }
    }
}
