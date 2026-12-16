import Accelerate
import AVFAudio
import Synchronization

/// Only the samples and routing that can change a rendered track are part of its cache key.
struct TrackRenderIdentity: Equatable, Sendable {
    struct Region: Equatable, Sendable {
        let samples: UUID?
        let layout: Data?
        let start: Int
        let range: Range<Int>
        let attack: Range<Int>?
        let release: Range<Int>?
        let attackShape: ClipFadeShape?
        let releaseShape: ClipFadeShape?
        let gainDB: Double

        init(_ region: TimelineRegion, source: AudioClip?) {
            samples = source?.sampleIdentity
            layout = source?.sourceFormat?.channelLayout
            start = region.start
            range = region.source
            attack = region.fadeInRange
            release = region.fadeOutRange
            attackShape = region.fadeInShape
            releaseShape = region.fadeOutShape
            gainDB = region.gainDB
        }
    }
    let rate: Double
    let mono: Bool
    let regions: [Region]
    let inserts: [PluginInsert]
    let depth: Double
    let automation: TrackAutomation?

    init(_ track: TimelineTrack, in project: TimelineProject) {
        rate = project.sampleRate
        mono = track.format == .mono
        regions = track.regions.map { region in
            Region(region, source: project.assets[region.asset])
        }
        inserts = track.inserts.filter { !$0.bypassed }
        depth = track.depth
        automation = track.automation
    }
}

/// Prefix maxima make an overlap query near the playhead independent of the
/// number of earlier, finished clips. Sum overlapping regions in document order.
struct TimelineRegionIndex: Sendable {
    private let positions: [Int]
    private let ends: [Int]
    private let regions: [TimelineRegion]

    init(_ regions: [TimelineRegion]) {
        self.regions = regions
        positions = regions.indices.sorted { regions[$0].start < regions[$1].start }
        var end = 0
        // Store the maximum end seen so far in start order. A long earlier region can still overlap
        // even when several later regions ended before the query.
        ends = positions.map { index in end = max(end, regions[index].end); return end }
    }

    func overlapping(_ range: Range<Int>) -> [TimelineRegion] {
        var lower = 0, upper = ends.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if ends[middle] <= range.lowerBound { lower = middle + 1 } else { upper = middle }
        }
        var found: [Int] = []
        for index in positions[lower...] {
            let region = regions[index]
            if region.start >= range.upperBound { break }
            if region.end > range.lowerBound { found.append(index) }
        }
        // Return overlaps in the project's original region order for consistent mixing.
        if found.count > 1 { found.sort() }
        return found.map { regions[$0] }
    }
}

struct FrozenTrack: Sendable {
    let identity: TrackRenderIdentity
    let audio: AudioClip
}

/// Read-ahead happens on the transport producer. Unprocessed tracks can be heard
/// at any timeline position without constructing or writing a master audio file.
final class TimelinePlaybackSource: Sendable {
    typealias Levels = TimelineMeterLevels
    private struct Block: Sendable {
        let audio: [[Float]]
        let levels: Levels
    }

    struct RecentAudio: Sendable {
        fileprivate struct Track: Equatable, Sendable {
            let id: UUID
            let gain: Double
            let pan: Double
            let stereoPan: Bool
            let mono: Bool
            let frozen: UUID?
            let regions: [TrackRenderIdentity.Region]
        }
        fileprivate struct Entry: Sendable {
            let range: Range<Int>
            let tracks: [Track]
            let audio: [[Float]]
            let levels: Levels
        }
        fileprivate let profiles: TimelineMeterProfiles
        fileprivate let rate: Double
        fileprivate let gain: Double
        fileprivate let blocks: [Entry]
    }
    private struct Cache: Sendable {
        var blocks: [Int: Block] = [:]
        var order: [Int] = []
        var meters: [Int: Levels] = [:]
        var meterOrder: [Int] = []
    }

    let project: TimelineProject
    let frozen: [UUID: FrozenTrack]
    let master: AudioClip?
    let frameCount: Int
    private let tracks: [TimelineTrack]
    private let trackIDs: Set<UUID>
    private let soloIDs: Set<UUID>
    private let busIDs: Set<UUID>
    private let regionIndices: [UUID: TimelineRegionIndex]
    private let masterGain: Float
    let profiles: TimelineMeterProfiles
    private let blockSize: Int
    private let cache = Mutex(Cache())

    private init(_ project: TimelineProject, frozen: [UUID: FrozenTrack], master: AudioClip? = nil, profiles: TimelineMeterProfiles = .init()) {
        self.profiles = profiles
        self.project = project
        self.frozen = frozen
        self.master = master
        tracks = project.audibleTracks
        trackIDs = Set(project.tracks.map(\.id))
        busIDs = project.busIDs
        soloIDs = Set(project.tracks.filter(\.solo).map(\.id))
        regionIndices = Dictionary(uniqueKeysWithValues: tracks.filter { frozen[$0.id] == nil }.map { ($0.id, TimelineRegionIndex($0.regions)) })
        frameCount = master?.frameCount ?? max(project.duration, frozen.values.map(\.audio.frameCount).max() ?? 0)
        masterGain = Float(pow(10, project.masterGainDB / 20))
        blockSize = max(1, min(8192, Int(project.sampleRate / 20)))
    }

    @concurrent static func prepare(_ project: TimelineProject, reusing old: [UUID: FrozenTrack] = [:], recent: RecentAudio? = nil, profiles: TimelineMeterProfiles = .init()) async throws -> TimelinePlaybackSource {
        try project.validate()
        guard project.duration > 0 else { throw TimelineFailure.invalid("Add audio to the project before playing or exporting it.") }
        var frozen: [UUID: FrozenTrack] = [:]
        var pending: [(TimelineTrack, TrackRenderIdentity)] = []
        let buses = project.busIDs
        for track in project.audibleTracks where !buses.contains(track.id) && !track.regions.isEmpty && (track.depth > 0 || track.inserts.contains { !$0.bypassed }) {
            let identity = TrackRenderIdentity(track, in: project)
            if let previous = old[track.id], previous.identity == identity { frozen[track.id] = previous }
            else { pending.append((track, identity)) }
        }

        // Stateful inserts need their history to reproduce arbitrary seeks, reverse
        // playback and tails. Prepare only affected tracks and bound concurrent jobs.
        try await withThrowingTaskGroup(of: (UUID, FrozenTrack).self) { group in
            for (index, item) in pending.enumerated() {
                // Wait for a completed render before starting the third or later job. This bounds
                // the number of live offline engines and plug-in workers.
                if index >= 2, let (id, track) = try await group.next() { frozen[id] = track }
                let (track, identity) = item
                group.addTask {
                    try Task.checkCancellation()
                    let end = track.regions.map(\.end).max() ?? 0
                    let regions = TimelineRegionIndex(track.regions)
                    let dry = try AudioClip.make(frames: end, sampleRate: project.sampleRate, channels: 2) { range in
                        try TimelineMixer.renderTrack(track, in: project, within: range, regions: regions.overlapping(range))
                    }
                    let wet = try await TimelineMixer.process(dry, inserts: identity.inserts, owner: track.name)
                    guard wet.channelCount == 2, wet.sampleRate == project.sampleRate else { throw AudioEditError.incompatibleFormat }
                    let blended = try track.automation?.blend(dry: dry, processed: wet) ?? wet
                    let audio = track.depth == 0 ? blended : try TrackDepth(distance: track.depth, rate: project.sampleRate).render(blended)
                    return (track.id, FrozenTrack(identity: identity, audio: audio))
                }
            }
            for try await (id, track) in group { frozen[id] = track }
        }

        // Buses are ordinary destinations. Sum post-fader group members
        // and sends before running the bus inserts exactly once. A bus can
        // also have clips of its own. Never reuse a return frozen against
        // another set of source tracks, send levels or solo state.
        if !buses.isEmpty {
            let inputs = TimelinePlaybackSource(project, frozen: frozen)
            for bus in project.audibleTracks where buses.contains(bus.id) {
                try Task.checkCancellation()
                let index = TimelineRegionIndex(bus.regions)
                let dry = try AudioClip.make(frames: inputs.frameCount, sampleRate: project.sampleRate, channels: 2) { block in
                    var audio = try inputs.planes(within: block, metering: false, destination: bus.id).audio
                    let clips = index.overlapping(block)
                    if !clips.isEmpty {
                        let local = try TimelineMixer.renderTrack(bus, in: project, within: block, regions: clips)
                        for channel in 0..<2 {
                            for i in local[channel].indices { audio[channel][i] += local[channel][i] }
                        }
                    }
                    return audio
                }
                let identity = TrackRenderIdentity(bus, in: project)
                let processed = try await TimelineMixer.process(dry, inserts: identity.inserts, owner: bus.name)
                let wet = try bus.automation?.blend(dry: dry, processed: processed) ?? processed
                let result = bus.depth == 0 ? wet : try TrackDepth(distance: bus.depth, rate: project.sampleRate).render(wet)
                guard result.channelCount == 2, result.sampleRate == project.sampleRate else { throw AudioEditError.incompatibleFormat }
                frozen[bus.id] = FrozenTrack(identity: identity, audio: result)
            }
        }

        let source = TimelinePlaybackSource(project, frozen: frozen, profiles: profiles)
        guard project.masterInserts.contains(where: { !$0.bypassed }) else {
            if let recent, !project.automatedMix { source.reuse(recent) }
            return source
        }
        // For random access with stateful master effects, render the track sum through the full
        // master chain first. Seek into that frozen output during playback.
        let input = try AudioClip.make(frames: source.frameCount, sampleRate: project.sampleRate, channels: 2) { range in
            try source.planes(within: range, metering: false).audio
        }
        let master = try await TimelineMixer.process(input, inserts: project.masterInserts, owner: "Master")
        guard master.channelCount == 2, master.sampleRate == project.sampleRate else { throw AudioEditError.incompatibleFormat }
        return TimelinePlaybackSource(project, frozen: frozen, master: master, profiles: profiles)
    }

    func matches(_ other: TimelineProject) -> Bool {
        Self.sameMix(project, other, tracks: tracks, soloIDs: soloIDs)
    }

    /// Changes to marker names, views and undo history need no new mix.
    /// Use the same decision for a running stream and the playback cache.
    static func sameMix(_ project: TimelineProject, _ other: TimelineProject) -> Bool {
        sameMix(project, other, tracks: project.audibleTracks, soloIDs: Set(project.tracks.filter(\.solo).map(\.id)))
    }

    private static func sameMix(_ project: TimelineProject, _ other: TimelineProject,
                                tracks: [TimelineTrack], soloIDs: Set<UUID>) -> Bool {
        guard soloIDs == Set(other.tracks.filter(\.solo).map(\.id)),
              project.sampleRate == other.sampleRate, project.duration == other.duration, project.masterGainDB == other.masterGainDB,
              project.masterInserts.filter({ !$0.bypassed }) == other.masterInserts.filter({ !$0.bypassed }) else { return false }
        let newTracks = other.audibleTracks
        return tracks.count == newTracks.count && zip(tracks, newTracks).allSatisfy { old, new in
            old.id == new.id && old.gainDB == new.gainDB && old.pan == new.pan && old.usesStereoPan == new.usesStereoPan
                && TrackRenderIdentity(old, in: project) == TrackRenderIdentity(new, in: other)
        }
    }

    private func contributors(in range: Range<Int>) -> [RecentAudio.Track] {
        tracks.map { track in
            let regions = regionIndices[track.id]?.overlapping(range) ?? []
            return RecentAudio.Track(id: track.id, gain: track.gainDB, pan: track.pan, stereoPan: track.usesStereoPan,
                                     mono: track.format == .mono, frozen: frozen[track.id]?.audio.sampleIdentity,
                                     regions: regions.map { TrackRenderIdentity.Region($0, source: project.assets[$0.asset]) })
        }
    }

    // Retain at most the recent audio blocks, without keeping a previous project
    // or its media alive. A region edit outside a cached block need not discard it.
    func recentAudio() -> RecentAudio? {
        guard !project.automatedMix else { return nil }
        guard master == nil else { return nil }
        let blocks = cache.withLock { value in value.order.compactMap { index in value.blocks[index].map { (index, $0) } } }
        guard !blocks.isEmpty else { return nil }
        let entries = blocks.map { index, block in
            let start = index * blockSize
            let range = start..<(start + block.audio[0].count)
            return RecentAudio.Entry(range: range, tracks: contributors(in: profiles.context(for: range, rate: project.sampleRate, count: frameCount)), audio: block.audio, levels: block.levels)
        }
        return RecentAudio(profiles: profiles, rate: project.sampleRate, gain: project.masterGainDB, blocks: entries)
    }

    private func reuse(_ recent: RecentAudio) {
        guard recent.profiles == profiles, recent.rate == project.sampleRate, recent.gain == project.masterGainDB else { return }
        for entry in recent.blocks {
            let start = entry.range.lowerBound
            guard start < frameCount, entry.range.count == min(blockSize, frameCount - start),
                  // Validate the identity of the regions that contributed to this block. Edits
                  // outside those contributions can still leave the cached block usable.
                  contributors(in: profiles.context(for: entry.range, rate: project.sampleRate, count: frameCount)) == entry.tracks else { continue }
            store(Block(audio: entry.audio, levels: entry.levels), at: start / blockSize)
        }
    }

    /// Bins are anchored to absolute timeline frames so seeks and reversals have
    /// the same meter values as forward playback. Only recently played audio is retained.
    private func block(at frame: Int) throws -> Block {
        let index = frame / blockSize
        if let hit = cache.withLock({ $0.blocks[index] }) { return hit }
        let start = index * blockSize
        let requested = start..<(start + min(blockSize, frameCount - start))
        let context = profiles.context(for: requested, rate: project.sampleRate, count: frameCount)
        let slice = (start - context.lowerBound)..<(requested.upperBound - context.lowerBound)
        let result = try planes(within: context, metering: true, meterSlice: slice)
        let audio = requested == context ? result.audio : result.audio.map { Array($0[slice]) }
        let block = Block(audio: audio, levels: result.levels)
        store(block, at: index)
        return block
    }

    private func store(_ block: Block, at index: Int) {
        cache.withLock { cache in
            if cache.blocks[index] == nil {
                if cache.order.count == 16 { cache.blocks.removeValue(forKey: cache.order.removeFirst()) }
                cache.order.append(index)
                cache.blocks[index] = block
            }
            if cache.meters[index] == nil {
                // Meter summaries are much smaller than stereo PCM blocks. Retain longer meter
                // history so the audible clock can still find the levels for earlier queued blocks.
                if cache.meterOrder.count == 128 { cache.meters.removeValue(forKey: cache.meterOrder.removeFirst()) }
                cache.meterOrder.append(index)
                cache.meters[index] = block.levels
            }
        }
    }

    func cachedLevels(at frame: Int) -> Levels {
        guard frame >= 0 && frame < frameCount else { return Levels() }
        return cache.withLock { $0.meters[frame / blockSize] } ?? Levels()
    }

    @concurrent func levels(at frame: Int) async throws -> Levels {
        guard frame >= 0 && frame < frameCount else { return Levels() }
        return try block(at: frame).levels
    }

    func fill(_ buffer: AVAudioPCMBuffer, within range: Range<Int>) throws -> Bool {
        guard buffer.frameLength == range.count else { return false }
        return try fill(buffer, within: range, at: 0)
    }

    func fill(_ buffer: AVAudioPCMBuffer, sequence: PlaybackSequence, offset: Int) throws -> Bool {
        let length = Int(buffer.frameLength)
        guard offset >= 0, length > 0, length <= sequence.streamLength - offset else { return false }
        var written = 0
        while written < length {
            let chunk = sequence.chunk(at: offset + written)
            if chunk.silence > 0 {
                let count = min(length - written, chunk.silence)
                guard !buffer.format.isInterleaved, let planes = buffer.floatChannelData else { return false }
                for channel in 0..<Int(buffer.format.channelCount) {
                    planes[channel].advanced(by: written).update(repeating: 0, count: count)
                }
                written += count
                continue
            }
            let available = chunk.audio
            let count = min(length - written, available.count)
            guard count > 0,
                  try fill(buffer, within: available.lowerBound..<(available.lowerBound + count), at: written) else { return false }
            written += count
        }
        return true
    }

    private func fill(_ buffer: AVAudioPCMBuffer, within range: Range<Int>, at offset: Int) throws -> Bool {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= frameCount,
              offset >= 0, range.count <= Int(buffer.frameLength) - offset,
              !buffer.format.isInterleaved, buffer.format.channelCount == 2, let output = buffer.floatChannelData else { return false }
        var frame = range.lowerBound
        while frame < range.upperBound {
            let block = try block(at: frame)
            let blockOffset = frame % blockSize
            let count = min(range.upperBound - frame, block.audio[0].count - blockOffset)
            for side in 0..<2 {
                block.audio[side].withUnsafeBufferPointer { input in
                    output[side].advanced(by: offset + (frame - range.lowerBound)).update(from: input.baseAddress! + blockOffset, count: count)
                }
            }
            frame += count
        }
        return true
    }

    func planes(within range: Range<Int>, metering: Bool, destination: UUID? = nil, meterSlice: Range<Int>? = nil) throws -> (audio: [[Float]], levels: Levels) {
        var sum = Array(repeating: [Float](repeating: 0, count: range.count), count: 2)
        let block = meterSlice ?? 0..<range.count
        var levels = Levels()
        func measure(_ id: UUID, _ side: Int, _ samples: [Float]) {
            levels.measure(samples, track: id, side: side, block: block, rate: self.project.sampleRate, profile: self.profiles.track)
        }
        for track in tracks {
            try Task.checkCancellation()
            let route = track.automation?.output.flatMap { trackIDs.contains($0) ? $0 : nil }
            let send = destination.flatMap { track.automation?.sends[$0] }
            let soloed = soloIDs.isEmpty || track.solo || destination.map(soloIDs.contains) == true ||
                (destination == nil && busIDs.contains(track.id))
            let routed = soloed && (route == destination || send != nil)
            guard routed || metering else { continue }
            let input: [[Float]]
            if let wet = frozen[track.id]?.audio {
                let end = min(wet.frameCount, range.upperBound)
                guard range.lowerBound < end else { if metering { levels.tracks[track.id] = 0 }; continue }
                input = (0..<2).map { side in
                    var samples = wet.samples(channel: side, in: range.lowerBound..<end)
                    if metering, end < range.upperBound { samples += repeatElement(0, count: range.upperBound - end) }
                    return samples
                }
            } else {
                let regions = regionIndices[track.id]?.overlapping(range) ?? []
                guard !regions.isEmpty else { if metering { levels.tracks[track.id] = 0 }; continue }
                input = try TimelineMixer.renderTrack(track, in: project, within: range, regions: regions)
            }
            if track.automation?.gain.active == true || track.automation?.pan.active == true || send != nil {
                let post = track.postFader(input, at: range.lowerBound, send: send)
                if metering { for side in 0..<2 { measure(track.id, side, post[side]) } }
                if routed && master == nil {
                    for side in 0..<2 {
                        for i in post[side].indices { sum[side][i] += post[side][i] }
                    }
                }
                continue
            }
            let pan = TrackPan(gainDB: track.gainDB, pan: track.pan, stereo: track.usesStereoPan)
            if metering {
                // Track peaks can still come from the individual post-fader signals when a frozen
                // master supplies the audible sum.
                pan.mix(input, into: &sum, adding: routed && master == nil) { side, channel in measure(track.id, side, channel) }
            } else { pan.mix(input, into: &sum, adding: routed && master == nil) }
        }
        if let master { sum = (0..<2).map { master.samples(channel: $0, in: range) } }
        else if destination == nil && masterGain != 1 {
            var gain = masterGain
            for side in 0..<2 {
                sum[side].withUnsafeMutableBufferPointer { values in
                    if let base = values.baseAddress { vDSP_vsmul(base, 1, &gain, base, 1, vDSP_Length(values.count)) }
                }
            }
        }
        if metering {
            for side in 0..<2 {
                levels.measure(sum[side], track: nil, side: side, block: block, rate: project.sampleRate, profile: profiles.master)
            }
        } else { levels.master = [] }
        return (sum, levels)
    }
}
