import Foundation

struct RestorableTake: Sendable {
    struct Input: Identifiable, Sendable {
        let source: ArmedInput
        let name: String
        let channels: Range<Int>
        let correction: Int
        var id: UUID { source.track }
        var displayName: String { source.numberedName ?? name }
        var routeDescription: String {
            let device: String
            switch source.route.source {
            case .system: device = "Mac audio"
            case .role: device = source.sourceName ?? "Project input"
            case .application(let bundle): device = bundle
            case .device(let uid): device = source.sourceName ?? uid
            }
            let first = source.route.firstChannel + 1
            let last = source.route.firstChannel + source.route.channels
            return source.route.channels == 1 ? "\(device), channel \(first)" : "\(device), channels \(first)–\(last)"
        }
    }

    enum Destination: Hashable, Sendable {
        case newTrack, skip, track(UUID)
    }

    struct Edit: Sendable {
        let project: TimelineProject
        let tracks: Set<UUID>
        let range: Range<Int>
    }

    let clip: AudioClip
    let inputs: [Input]
    let startFrame: Int

    /// Automatic removal needs the same routing checks as a restore.
    /// A zero-length clip verifies offsets against the recorded channel
    /// count without decoding an entire multi-hour take a second time.
    static func validatedManifest(in folder: URL, for parts: TakeSegments) throws -> RecordingSession.TakeManifest {
        let data = try LocalAudioPackage.readManifest(at: folder.appending(path: "Routes.json"))
        let manifest = try JSONDecoder().decode(RecordingSession.TakeManifest.self, from: data)
        let count = manifest.routes.count
        guard manifest.sampleRate.isFinite, (1...768_000).contains(manifest.sampleRate), count > 0,
              manifest.offsets.count == count, manifest.timingCorrections.map({ $0.count == count }) ?? true,
              manifest.routes.allSatisfy({ $0.route.validProjectConfiguration }),
              Set(manifest.routes.map(\.track)).count == count else {
            throw TimelineFailure.invalid("The take’s routing information is incomplete.")
        }
        let layout = try AudioClip.silence(frames: 0, sampleRate: manifest.sampleRate, channels: parts.channels)
        for index in manifest.routes.indices { _ = try manifest.channelRange(for: index, in: layout) }
        return manifest
    }

    @concurrent static func read(_ take: RecoverableTake) async throws -> Self {
        let parts = try TakeSegments(take.audio)
        let manifest = try validatedManifest(in: take.id, for: parts)
        let clip = try parts.audio(at: manifest.sampleRate)
        guard clip.frameCount > 0 else { throw TimelineFailure.invalid("This take contains no readable audio frames.") }
        let inputs = try manifest.routes.enumerated().map { index, source in
            let range = try manifest.channelRange(for: index, in: clip)
            let title = source.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Input(source: source, name: title.flatMap { $0.isEmpty ? nil : $0 } ?? "Input \(index + 1)",
                         channels: range, correction: manifest.timingCorrections?[index] ?? 0)
        }
        return Self(clip: clip, inputs: inputs, startFrame: manifest.measuredStartFrame ?? manifest.startFrame)
    }

    func defaultMapping(in project: TimelineProject) -> [UUID: Destination] {
        Dictionary(uniqueKeysWithValues: inputs.map { input in
            let matched = project.tracks.first { !$0.locked && $0.id == input.id }
            return (input.id, matched.map { .track($0.id) } ?? .newTrack)
        })
    }

    @concurrent func audition(_ input: Input) async throws -> AudioClip {
        try clip.selectingChannels(Array(input.channels))
    }

    func placement(of input: Input, at rate: Double) throws -> Int {
        // Undo the recorded input's advance in take coordinates first, then rescale the placement
        // to the destination project's frame rate.
        let (origin, overflow) = startFrame.subtractingReportingOverflow(input.correction)
        guard !overflow, let frame = Int(exactly: (Double(origin) * rate / clip.sampleRate).rounded()), frame > Int.min else {
            throw AudioEditError.invalidRange
        }
        return frame
    }

    @concurrent func prepare(in project: TimelineProject, mapping: [UUID: Destination]) async throws -> Edit {
        var next = project
        var affected = Set<UUID>()
        var firstStart: Int?
        var lastEnd = 0
        for input in inputs {
            try Task.checkCancellation()
            let target = mapping[input.id] ?? .skip
            guard target != .skip else { continue }
            let index: Int
            if case .track(let id) = target {
                guard let existing = next.tracks.firstIndex(where: { $0.id == id && !$0.locked }) else {
                    throw TimelineFailure.invalid("The destination track is unavailable or locked.")
                }
                index = existing
            } else {
                let id = next.mediaTracks.contains(where: { $0.id == input.id }) ? UUID() : input.id
                let source = input.source
                let inserts = source.inserts.map { insert in
                    var copy = insert
                    copy.id = UUID()
                    return copy
                }
                var track = TimelineTrack(id: id, name: input.name, gainDB: source.gainDB, pan: source.pan,
                                          input: source.route, inserts: inserts,
                                          format: source.format ?? (input.channels.count == 1 ? .mono : .stereo),
                                          stereoPanning: source.stereoPanning)
                track.depth = source.depth ?? 0
                next.tracks.append(track)
                index = next.tracks.count - 1
            }
            guard affected.insert(next.tracks[index].id).inserted else {
                throw TimelineFailure.invalid("Choose a separate destination track for each input.")
            }
            let scaled = try placement(of: input, at: project.sampleRate)
            let start = max(0, scaled), trim = max(0, -scaled)
            let audio = try await audition(input).converted(toSampleRate: project.sampleRate, channels: input.channels.count)
            guard trim < audio.frameCount, start <= Int.max - (audio.frameCount - trim) else {
                throw TimelineFailure.invalid("The restored input falls outside the available project time.")
            }
            let asset = UUID()
            next.assets[asset] = audio
            let region = TimelineRegion(asset: asset, name: input.name + " take", start: start, source: trim..<audio.frameCount)
            next.tracks[index].regions.append(region)
            firstStart = min(firstStart ?? start, start)
            lastEnd = max(lastEnd, region.end)
        }
        guard let firstStart else { throw TimelineFailure.invalid("Choose at least one input to restore.") }
        try next.validate()
        return Edit(project: next, tracks: affected, range: firstStart..<lastEnd)
    }
}

extension TimelineSession {
    func restoreTake(_ edit: RestorableTake.Edit, revision expected: UUID) throws {
        guard editingAvailable, revision == expected else { throw TimelineFailure.invalid("The destination project changed. Review the track choices and try again.") }
        guard commitCapture(edit.project, action: "Restore Recorded Take", selecting: edit.range) else { throw AudioEditError.invalidRange }
        selectedTracks = edit.tracks
        requestTrackFocus(selectedTrack?.id)
    }
}
