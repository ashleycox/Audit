import Foundation

enum TimelineFailure: LocalizedError {
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let detail): detail
        }
    }
}

struct TimelineRegion: Codable, Identifiable, Hashable, Sendable {
    static let gainRange = -96.0...24.0

    var id = UUID()
    var asset: UUID
    var name: String
    var start: Int
    var source: Range<Int>
    var fadeIn = 0
    var fadeOut = 0
    // A missing shape is a linear ramp, including in earlier projects.
    var fadeInShape: ClipFadeShape?
    var fadeOutShape: ClipFadeShape?
    // The move policy travels with this clip. Earlier versions always mixed
    // overlaps, so omitting the value retains their behaviour.
    var overlapBehaviour: String?
    private(set) var storedGainDB: Double?
    var gainDB: Double {
        get { storedGainDB ?? 0 }
        set { storedGainDB = newValue == 0 ? nil : newValue }
    }
    // A split through a ramp retains its original source-frame coordinates and slope.
    private(set) var inheritedFadeIn: Range<Int>?
    private(set) var inheritedFadeOut: Range<Int>?
    var fadeInRange: Range<Int>? {
        inheritedFadeIn ?? (fadeIn > 0 ? source.lowerBound..<(source.lowerBound + fadeIn) : nil)
    }
    var fadeOutRange: Range<Int>? {
        inheritedFadeOut ?? (fadeOut > 0 ? (source.upperBound - fadeOut)..<source.upperBound : nil)
    }
    var end: Int { start + source.count }

    /// The source stays in the package when an edit splits or trims a region.
    func intersecting(_ interval: Range<Int>, offset: Int = 0) -> Self? {
        let lower = max(interval.lowerBound, start)
        let upper = min(interval.upperBound, end)
        guard lower < upper else { return nil }
        var result = self
        result.start = lower + offset
        result.setSource((source.lowerBound + (lower - start))..<(source.lowerBound + (upper - start)),
                         fadeIn: fadeIn, fadeOut: fadeOut)
        return result
    }

    mutating func setSource(_ range: Range<Int>, fadeIn requestedIn: Int, fadeOut requestedOut: Int) {
        let oldSource = source
        let attack = fadeInRange
        let release = fadeOutRange
        // Trimming preserves existing samples. Changing a fade creates a new ramp at the edited edge.
        let retainIn = requestedIn == fadeIn && oldSource.contains(range.lowerBound)
        let retainOut = requestedOut == fadeOut && oldSource.contains(range.upperBound - 1)
        source = range
        // Keep the original fade curve when a trim leaves part of it visible, so unaffected samples
        // retain their gains.
        if retainIn, let attack {
            fadeIn = attack.clamped(to: range).count
            inheritedFadeIn = fadeIn > 0 && attack.count != fadeIn ? attack : nil
        } else {
            fadeIn = min(requestedIn, range.count)
            inheritedFadeIn = nil
        }
        if retainOut, let release {
            fadeOut = release.clamped(to: range).count
            inheritedFadeOut = fadeOut > 0 && release.count != fadeOut ? release : nil
        } else {
            fadeOut = min(requestedOut, range.count)
            inheritedFadeOut = nil
        }
    }

    func editing(start: Int, lower: Int, upper: Int, fadeIn: Int, fadeOut: Int, gainDB: Double, mediaFrames: Int) -> Self? {
        // Validate source bounds and reserve enough space for the derived timeline end before
        // constructing the region.
        guard lower >= 0, lower < upper, upper <= mediaFrames, start >= 0, start <= Int.max - (upper - lower),
              fadeIn == self.fadeIn || (0...(upper - lower)).contains(fadeIn),
              fadeOut == self.fadeOut || (0...(upper - lower)).contains(fadeOut),
              Self.gainRange.contains(gainDB) else { return nil }
        var edited = self
        edited.start = start
        edited.setSource(lower..<upper, fadeIn: fadeIn, fadeOut: fadeOut)
        edited.gainDB = gainDB
        return edited
    }

    mutating func crossfadeOutgoing(through end: Int, frames: Int) {
        setSource(source.lowerBound..<end, fadeIn: fadeIn, fadeOut: frames)
        inheritedFadeOut = nil
    }

    mutating func crossfadeIncoming(from lower: Int, at frame: Int, frames: Int) {
        start = frame
        setSource(lower..<source.upperBound, fadeIn: frames, fadeOut: fadeOut)
        inheritedFadeIn = nil
    }

    func validInheritedFades(mediaFrames: Int) -> Bool {
        if let ramp = inheritedFadeIn {
            guard ramp.lowerBound >= 0, ramp.upperBound <= mediaFrames, ramp.contains(source.lowerBound),
                  ramp.clamped(to: source).count == fadeIn else { return false }
        }
        if let ramp = inheritedFadeOut {
            guard ramp.lowerBound >= 0, ramp.upperBound <= mediaFrames, ramp.contains(source.upperBound - 1),
                  ramp.clamped(to: source).count == fadeOut else { return false }
        }
        return true
    }
}

enum TrackFormat: String, Codable, CaseIterable, Sendable {
    case mono, stereo
}

struct TrackFolder: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var parentID: UUID?
}

struct CombinedSource: Codable, Sendable {
    var index: Int
    var track: TimelineTrack
}

struct TimelineTrack: Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var regions: [TimelineRegion] = []
    // A track can retain time beyond its last audible region, such as after a silence edit. Its
    // duration includes that gap for playback and editing.
    var retainedEnd = 0
    var duration: Int { max(retainedEnd, regions.lazy.map(\.end).max() ?? 0) }
    var gainDB = 0.0
    var pan = 0.0
    var muted = false
    var solo = false
    var locked = false
    var armed = false
    var monitorsInput = false
    var input: RecordingRoute?
    var inserts: [PluginInsert] = []
    var folderID: UUID?
    var format: TrackFormat?
    var stereoPanning: Bool?
    var usesStereoPan: Bool { format != .mono && (stereoPanning ?? (format == .stereo)) }
    var storedDepth: Double?
    var depth: Double {
        get { storedDepth ?? 0 }
        set { storedDepth = newValue }
    }
    var automation: TrackAutomation?
    var takeLane: TakeLane?
    var combinedSources: [CombinedSource]?
    var combinedFolders: [TrackFolder]?
    // Missing presentation and grouping metadata in earlier projects keeps
    // the standard lane appearance and independent editing behaviour.
    var colour: String?
    var height: Double?
    var editGroup: UUID?
    var automationInterpolation: String?

    var collectedSources: [TimelineTrack] {
        [self] + (combinedSources ?? []).flatMap { $0.track.collectedSources }
    }
}

struct TimelineProject: Sendable {
    var sampleRate: Double = 48_000
    var tracks: [TimelineTrack] = []
    var assets: [UUID: AudioClip] = [:]
    var missingMedia: [UUID: TimelineMediaRequirement] = [:]
    var masterGainDB = 0.0
    var masterInserts: [PluginInsert] = []
    var folders: [TrackFolder] = []
    var originalSound: LayeredSound.Source?
    var projectCues: [AudioClip.Cue] = []
    var namedRanges: [TimelineNamedRange] = []
    var programmeClock: ProgrammeTimecode?
    // A chain is valid only while the arrangement has been changed by
    // reviewed batches. Unrelated edits end it without deleting checkpoints.
    var attachedAnalysis: ProjectAnalysis?
    var keepsEditHistory = false
    var appliedReview: UUID?
    var preferences: Data?
    var review: ProjectEditReview?
    var reviewVersions: [ProjectEditReview.Version] = []
    let archivedMedia = ArchivedTimelineMedia()

    // Combined strips retain their original tracks for Restore Sources. The media inventory
    // includes these hidden tracks so their assets survive a save.
    var mediaTracks: [TimelineTrack] { tracks.flatMap(\.collectedSources) }

    var referencedMedia: Set<UUID> {
        // Hidden versions can reference a recording trimmed out of the active
        // arrangement. Keep it alive without adding it to playback or mixing.
        let history = reviewVersions.flatMap { $0.tracks.flatMap(\.collectedSources) }
        return (mediaTracks + history).reduce(into: Set<UUID>()) { ids, track in
            ids.formUnion(track.regions.lazy.map(\.asset))
        }
    }

    func retainingReferencedMedia() -> Self {
        let referenced = referencedMedia
        var result = self
        if assets.keys.contains(where: { !referenced.contains($0) }) {
            result.assets = assets.filter { referenced.contains($0.key) }
        }
        if !projectCues.isEmpty {
            let end = duration
            result.projectCues.removeAll { !(0...end).contains($0.frame) }
        }
        if !namedRanges.isEmpty {
            let bounds = 0..<duration
            result.namedRanges = namedRanges.compactMap { $0.limited(to: bounds) }
        }
        return result
    }

    func format(of track: TimelineTrack) -> TrackFormat {
        if let format = track.format { return format }
        let layouts = track.regions.compactMap { assets[$0.asset]?.channelCount ?? missingMedia[$0.asset]?.channels }
        if layouts.isEmpty { return track.input?.channels == 1 ? .mono : .stereo }
        return layouts.allSatisfy { $0 == 1 } ? .mono : .stereo
    }

    var duration: Int { tracks.lazy.map(\.duration).max() ?? 0 }

    var audibleTracks: [TimelineTrack] {
        let solos = Set(tracks.filter(\.solo).map(\.id))
        if solos.isEmpty { return tracks.filter { !$0.muted } }
        // A soloed source still passes through its returns. Soloing a bus
        // includes its inputs without opening unrelated dry routes.
        let destinations = Set(tracks.filter(\.solo).flatMap { $0.automation?.destinations ?? [] })
        return tracks.filter { track in
            !track.muted && (track.solo || destinations.contains(track.id) ||
                !(track.automation?.destinations.isDisjoint(with: solos) ?? true))
        }
    }

    var monitoredTracks: [TimelineTrack] { audibleTracks.filter { $0.armed && $0.monitorsInput } }

    func validate(allowMissingMedia: Bool = false) throws {
        try validateRouting()
        guard allowMissingMedia || missingMedia.isEmpty else {
            throw TimelineFailure.invalid("Relink the missing project media first.")
        }
        guard sampleRate.isFinite, (1...768_000).contains(sampleRate),
              masterGainDB.isFinite, (-96...24).contains(masterGainDB),
              Set(mediaTracks.map(\.id)).count == mediaTracks.count,
              Set(folders.map(\.id)).count == folders.count,
              tracks.allSatisfy({ track in track.folderID.map { id in folders.contains { $0.id == id } } ?? true }) else {
            throw TimelineFailure.invalid("The project format or track list is invalid.")
        }
        let foldersByID = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) })
        var validated = Set<UUID>()
        for folder in folders {
            var path = Set<UUID>()
            var parent: UUID? = folder.id
            // Stop walking once a previously checked ancestor is reached. A repeat in the current
            // path instead indicates a folder cycle.
            while let id = parent, !validated.contains(id) {
                guard path.insert(id).inserted, let next = foldersByID[id] else {
                    throw TimelineFailure.invalid("A track folder contains a loop or has a missing parent.")
                }
                parent = next.parentID
            }
            validated.formUnion(path)
        }
        var regionIDs = Set<UUID>()
        for track in mediaTracks {
            guard track.retainedEnd >= 0, track.gainDB.isFinite, (-96...24).contains(track.gainDB),
                  track.pan.isFinite, (-1...1).contains(track.pan), track.depth.isFinite, (0...1).contains(track.depth),
                  track.combinedSources?.allSatisfy({ $0.index >= 0 }) ?? true else {
                throw TimelineFailure.invalid("A track has invalid mixer settings.")
            }
            for region in track.regions {
                let mediaFrames: Int
                if let clip = assets[region.asset], clip.sampleRate == sampleRate {
                    mediaFrames = clip.frameCount
                } else if let missing = missingMedia[region.asset], allowMissingMedia {
                    mediaFrames = missing.frames ?? Int.max
                } else {
                    throw TimelineFailure.invalid("A clip is missing its original audio.")
                }
                guard regionIDs.insert(region.id).inserted, region.source.lowerBound >= 0,
                      !region.source.isEmpty, region.source.upperBound <= mediaFrames,
                      region.start >= 0, region.start <= Int.max - region.source.count,
                      region.fadeIn >= 0, region.fadeIn <= region.source.count,
                      region.fadeOut >= 0, region.fadeOut <= region.source.count,
                      TimelineRegion.gainRange.contains(region.gainDB),
                      region.validInheritedFades(mediaFrames: mediaFrames) else {
                    throw TimelineFailure.invalid("A clip has missing media or invalid sample bounds.")
                }
            }
        }
    }

    mutating func delete(_ interval: Range<Int>, in trackIDs: Set<UUID>, closeGap: Bool, rippleNamedRanges: Bool = true) throws {
        guard !interval.isEmpty, interval.lowerBound >= 0 else { return }
        guard !tracks.contains(where: { trackIDs.contains($0.id) && $0.locked }) else {
            throw TimelineFailure.invalid("Unlock the affected tracks before editing this range.")
        }
        // Ripple project-wide markers and names only when every track moves through the same cut. A
        // track-only edit keeps those coordinates anchored to the project.
        if closeGap, tracks.allSatisfy({ trackIDs.contains($0.id) }) {
            projectCues = projectCues.compactMap { cue in
                if interval.contains(cue.frame) { return nil }
                return cue.frame >= interval.upperBound ? cue.moved(to: cue.frame - interval.count) : cue
            }
            if rippleNamedRanges { namedRanges = namedRanges.compactMap { $0.removing(interval) } }
        }
        for index in tracks.indices where trackIDs.contains(tracks[index].id) {
            let end = tracks[index].duration
            if closeGap, var automation = tracks[index].automation {
                for parameter in TrackAutomation.Parameter.allCases { automation[parameter].ripple(interval) }
                tracks[index].automation = automation
            }
            if !closeGap {
                tracks[index].retainedEnd = end
            } else if tracks[index].retainedEnd > interval.lowerBound {
                tracks[index].retainedEnd -= min(interval.count, tracks[index].retainedEnd - interval.lowerBound)
            }
            tracks[index].regions = tracks[index].regions.flatMap { region -> [TimelineRegion] in
                if region.end <= interval.lowerBound { return [region] }
                if region.start >= interval.upperBound {
                    var shifted = region
                    if closeGap { shifted.start -= interval.count }
                    return [shifted]
                }
                let left = region.intersecting(0..<interval.lowerBound)
                var right = region.intersecting(interval.upperBound..<max(interval.upperBound, region.end),
                                               offset: closeGap ? -interval.count : 0)
                if left != nil { right?.id = UUID() }
                return [left, right].compactMap { $0 }
            }
        }
    }

    func validateNamedRanges() throws {
        guard !namedRanges.isEmpty else { return }
        let end = duration
        guard Set(namedRanges.map(\.id)).count == namedRanges.count,
              namedRanges.allSatisfy({ $0.frames.upperBound <= end }) else {
            throw TimelineFailure.invalid("A named range is duplicated or extends past the timeline.")
        }
    }
}
