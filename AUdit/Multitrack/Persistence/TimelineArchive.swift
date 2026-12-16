import Foundation

struct TimelineMediaRequirement: Codable, Sendable {
    var frames: Int?
    var channels: Int?
    var problem: String?
    var cues: [AudioClip.Cue]?
    var speakerLayout: Data?
    var rack: RackPlan?
    var broadcast: Data?
    var xmlReference: UInt64?
    var clockOverflow: Bool?
}

enum TimelineArchive {
    private struct Manifest: Codable {
        var version = 2
        var sampleRate: Double
        var tracks: [TimelineTrack]
        var masterGainDB: Double
        var masterInserts: [PluginInsert]
        var projectCues: [AudioClip.Cue]?
        var namedRanges: [TimelineNamedRange]?
        var folders: [TrackFolder]?
        var originalSound: LayeredSound.Source?
        var programmeClock: ProgrammeTimecode?
        var attachedAnalysis: ProjectAnalysis?
        var keepsEditHistory: Bool?
        var appliedReview: UUID?
        var preferences: Data?
        var review: ProjectEditReview?
        var reviewVersions: [ProjectEditReview.Version]?
        var media: [UUID: TimelineMediaRequirement]?
    }

    static func read(from directory: URL) throws -> TimelineProject {
        try Task.checkCancellation()
        let data = try LocalAudioPackage.readManifest(at: directory.appending(path: ProjectPreviewSummary.manifestFilename))
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        // Continue accepting both supported package versions. Older manifests can omit some media
        // requirements.
        guard (1...2).contains(manifest.version) else { throw TimelineFailure.invalid("This project version is unsupported.") }
        var project = TimelineProject(sampleRate: manifest.sampleRate, tracks: manifest.tracks,
                                      masterGainDB: manifest.masterGainDB, masterInserts: manifest.masterInserts, folders: manifest.folders ?? [], originalSound: manifest.originalSound)
        project.programmeClock = manifest.programmeClock
        project.attachedAnalysis = manifest.attachedAnalysis
        project.keepsEditHistory = manifest.keepsEditHistory ?? false
        project.appliedReview = manifest.appliedReview
        project.preferences = manifest.preferences
        project.review = manifest.review
        project.reviewVersions = manifest.reviewVersions ?? []
        let media = directory.appending(path: "Media")
        let hasMediaDirectory = ArchivedTimelineMedia.Revision(at: media, directory: true) != nil
        var verified = [UUID: ArchivedTimelineMedia.Entry]()
        for id in project.referencedMedia {
            try Task.checkCancellation()
            let url = mediaURL(for: id, in: directory)
            var requirement = manifest.media?[id] ?? TimelineMediaRequirement()
            guard requirement.frames.map({ $0 > 0 }) ?? true, requirement.channels.map({ $0 > 0 }) ?? true else {
                throw TimelineFailure.invalid("A project media descriptor is invalid.")
            }
            // Load present media and record missing assets for relinking so the editable
            // arrangement remains available.
            // Match Quick Look. A link under Media, or a link in place of
            // Media itself, is not an embedded recording. Only an explicit
            // relink may read a substitute outside the package.
            if hasMediaDirectory, let original = ArchivedTimelineMedia.Revision(at: url) {
                do {
                    // Load the PCM first, then restore the metadata carried by the project
                    // manifest. The archived CAF keeps sample bytes independently of layout and cue
                    // edits.
                    var clip = try AudioFiles.read(url)
                    try restore(&clip, at: url, requirement: requirement, rate: project.sampleRate)
                    let bytes = TimelinePCM.archivedByteCount(url, for: clip)
                    guard original == ArchivedTimelineMedia.Revision(at: url) else { throw AudioEditError.unreadableAudio }
                    project.assets[id] = clip
                    if let bytes {
                        verified[id] = .init(samples: clip.sampleIdentity, revision: original, payloadBytes: bytes)
                    }
                } catch is CancellationError { throw CancellationError() } catch {
                    requirement.problem = error.localizedDescription
                    project.missingMedia[id] = requirement
                }
            } else {
                project.missingMedia[id] = requirement
            }
        }
        try project.validate(allowMissingMedia: true)
        project.projectCues = manifest.projectCues ?? []
        project.namedRanges = manifest.namedRanges ?? []
        try validateAnnotations(project)
        project.archivedMedia.remember(verified, mediaDirectory: media)
        return project
    }

    /// Both directions must apply the same bounds after validating all
    /// region ends. A marker exactly at the end is legal.
    private static func validateAnnotations(_ project: TimelineProject) throws {
        let end = project.duration
        guard project.projectCues.allSatisfy({ (0...end).contains($0.frame) }) else {
            throw TimelineFailure.invalid("A project marker is outside the timeline.")
        }
        try project.validateNamedRanges()
    }

    struct MediaWrites {
        var encodedBytes: Int64 = 0
        var copiedBytes: Int64 = 0
        var clonedBytes: Int64 = 0
    }

    /// AppKit ultimately replaces the requested URL with the completed package.
    /// Reject an audio filename even when the original has been moved or deleted.
    @discardableResult static func checkPackageDestination(_ url: URL, originalSound: URL? = nil) throws -> SaveDestination {
        var directory = ObjCBool(false)
        if originalSound?.standardizedFileURL == url.standardizedFileURL || (try? AudioFiles.inferredEncoding(url, clip: .empty)) != nil ||
            (FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && !directory.boolValue) {
            throw TimelineFailure.invalid("Choose a separate project destination to keep the original sound file.")
        }
        return try SaveDestination(url, packageManifest: ProjectPreviewSummary.manifestFilename)
    }

    /// Project.json is a common name. An ordinary folder containing one
    /// must never be mistaken for a replaceable AUdit package. Decode the
    /// index on the writer's queue, without loading the old PCM again.
    static func validateReplacement(_ target: SaveDestination) throws {
        try target.requireUnchanged()
        guard target.replacesExisting else { return }
        let file = target.url.appending(path: ProjectPreviewSummary.manifestFilename)
        let data = try LocalAudioPackage.readManifest(at: file)
        guard let previous = try? JSONDecoder().decode(Manifest.self, from: data),
              (1...2).contains(previous.version) else {
            throw TimelineFailure.invalid("Choose a new name. “\(target.url.lastPathComponent)” does not contain a supported AUdit project.")
        }
    }

    /// Complete the new package on the destination volume before replacing the original.
    /// This also protects direct archive writes outside NSDocument's safe-write path.
    @discardableResult static func write(_ project: TimelineProject, to directory: URL,
                                         allowCloning: Bool = true, soundRecovery: LayeredSoundRecovery? = nil,
                                         remembersArchive: Bool = true, listeningPreview: AudioClip? = nil) throws -> MediaWrites {
        try project.validate()
        try validateAnnotations(project)
        let target = try checkPackageDestination(directory)
        try validateReplacement(target)
        let manager = FileManager.default
        let temporary = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: directory, create: true)
        defer { try? manager.removeItem(at: temporary) }
        let staged = temporary.appending(path: "Project", directoryHint: .isDirectory)
        try manager.createDirectory(at: staged.appending(path: "Media"), withIntermediateDirectories: true)
        let ids = project.referencedMedia
        var verified = [UUID: ArchivedTimelineMedia.Entry]()
        var writes = MediaWrites()
        for id in ids {
            try Task.checkCancellation()
            guard let clip = project.assets[id] else { throw TimelineFailure.invalid("A clip is missing its audio.") }
            // History can retain media no longer used by a live track.
            // Enforce the same requirements as the reader for every asset.
            guard clip.frameCount > 0, clip.sampleRate == project.sampleRate else {
                throw TimelineFailure.invalid("A project recording is empty or uses a different sample rate.")
            }
            let url = mediaURL(for: id, in: staged)
            if let rack = clip.rack {
                try rack.validate(for: clip)
                try LocalAudioPackage.write(rack.dry, to: url.appendingPathExtension("dry.caf"))
            }
            let bytes: Int64
            // Reuse a checked archive revision when the clip still shares its samples. Newly
            // written media must be reopened and verified before publication.
            if let reused = try project.archivedMedia.stage(id, clip: clip, at: url, allowClone: allowCloning) {
                bytes = reused.payloadBytes
                switch reused.method {
                case .cloned: writes.clonedBytes += bytes
                case .copied: writes.copiedBytes += bytes
                }
            } else {
                try TimelinePCM.write(clip, to: url)
                bytes = try TimelinePCM.verify(url, against: clip)
                writes.encodedBytes += bytes
            }
            if let revision = ArchivedTimelineMedia.Revision(at: url) {
                verified[id] = .init(samples: clip.sampleIdentity, revision: revision, payloadBytes: bytes)
            }
        }
        // Record the bounds and layout for every referenced asset so later opening or relinking can
        // validate it before resolving regions.
        let media = project.assets.filter { ids.contains($0.key) }.mapValues {
            TimelineMediaRequirement(frames: $0.frameCount, channels: $0.channelCount, cues: $0.cuePoints.isEmpty ? nil : $0.cuePoints,
                                     speakerLayout: $0.sourceFormat?.channelLayout, rack: $0.rack?.plan,
                                     broadcast: $0.sourceFormat?.containerTags["bext"], xmlReference: $0.sourceFormat?.xmlReference,
                                     clockOverflow: $0.sourceFormat?.clockOverflow)
        }
        let manifest = Manifest(sampleRate: project.sampleRate, tracks: project.tracks,
                                masterGainDB: project.masterGainDB, masterInserts: project.masterInserts,
                                projectCues: project.projectCues.isEmpty ? nil : project.projectCues,
                                namedRanges: project.namedRanges.isEmpty ? nil : project.namedRanges,
                                folders: project.folders, originalSound: project.originalSound,
                                programmeClock: project.programmeClock, attachedAnalysis: project.attachedAnalysis,
                                keepsEditHistory: project.keepsEditHistory ? true : nil,
                                appliedReview: project.appliedReview, preferences: project.preferences, review: project.review, reviewVersions: project.reviewVersions.isEmpty ? nil : project.reviewVersions,
                                media: media)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let index = staged.appending(path: ProjectPreviewSummary.manifestFilename)
        let encoded = try encoder.encode(manifest)
        try encoded.write(to: index, options: .atomic)
        // PCM is already verified above. Check the exact index bytes
        // without reopening every recording in a large project.
        guard try LocalAudioPackage.readManifest(at: index) == encoded else { throw CocoaError(.fileWriteUnknown) }
        if let listeningPreview {
            let audio = staged.appending(path: ProjectPreviewSummary.listeningFilename)
            do {
                try AudioFiles.write(listeningPreview, to: audio, encoding: .wave, settings: ProjectListeningPreview.encoder)
            } catch is CancellationError { throw CancellationError() } catch {
                // The portable project remains valid when its optional excerpt cannot be encoded.
                try? manager.removeItem(at: audio)
            }
        }
        if let soundRecovery {
            try PropertyListEncoder().encode(soundRecovery).write(to: staged.appending(path: LayeredSoundRecovery.filename), options: .atomic)
            guard try LayeredSoundRecovery.read(from: staged) != nil else { throw CocoaError(.fileWriteUnknown) }
        }
        try target.publish(staged)
        // Point reuse at the published package directory only after the stage has moved into its
        // final path.
        if remembersArchive { project.archivedMedia.remember(verified, mediaDirectory: directory.appending(path: "Media")) }
        return writes
    }

    /// Loading and relinking restore the same project-only metadata. In
    /// particular, a rendered asset alone cannot reconstruct a live rack.
    private static func restore(_ clip: inout AudioClip, at url: URL, requirement: TimelineMediaRequirement, rate: Double) throws {
        // The archived PCM owns its sample packing. Bring back only
        // the clock metadata not carried by that CAF payload.
        if let broadcast = requirement.broadcast { clip.sourceFormat?.containerTags["bext"] = broadcast }
        clip.sourceFormat?.xmlReference = requirement.xmlReference
        clip.sourceFormat?.clockOverflow = requirement.clockOverflow
        if let rack = requirement.rack {
            clip.rack = try RackSnapshot.read(rack, from: url.appendingPathExtension("dry.caf"), for: clip)
        }
        if let layout = requirement.speakerLayout { clip.sourceFormat?.channelLayout = layout }
        if let cues = requirement.cues { clip.cuePoints = cues }
        try check(clip, requirement: requirement, rate: rate)
    }

    @concurrent static func relink(_ review: MediaReview, in project: TimelineProject) async throws -> TimelineProject {
        // Publish the set as one project change. If any revision changes
        // during the read, leave all previous assets and the review intact.
        var result = project
        for row in review.sources {
            guard let id = row.asset, let candidate = row.selected else { continue }
            try Task.checkCancellation()
            try candidate.check()
            result = try await relink(id, in: result, to: candidate.url)
            try candidate.check()
        }
        return result
    }

    @concurrent static func relink(_ id: UUID, in project: TimelineProject, to url: URL) async throws -> TimelineProject {
        guard let requirement = project.missingMedia[id] else {
            throw TimelineFailure.invalid("This source has already been located.")
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var clip = try TimelinePCM.read(url, at: project.sampleRate)
        try Task.checkCancellation()
        try restore(&clip, at: url, requirement: requirement, rate: project.sampleRate)
        var replacement = project
        replacement.assets[id] = clip
        replacement.missingMedia.removeValue(forKey: id)
        try replacement.validate(allowMissingMedia: true)
        return replacement
    }

    private static func check(_ clip: AudioClip, requirement: TimelineMediaRequirement, rate: Double) throws {
        guard clip.sampleRate == rate,
              requirement.frames.map({ $0 == clip.frameCount }) ?? true,
              requirement.channels.map({ $0 == clip.channelCount }) ?? true else {
            throw TimelineFailure.invalid("Choose the original source with the same length and channel layout after import at the project rate.")
        }
    }

    private static func mediaURL(for id: UUID, in directory: URL) -> URL {
        directory.appending(path: "Media").appending(path: id.uuidString).appendingPathExtension("caf")
    }
}
