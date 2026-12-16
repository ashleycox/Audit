import Foundation

/// Proves that a range in a prior mix still has the same source audio, channel routing and gain.
/// Building the index is independent of the number of transcript words. Each subsequent lookup is logarithmic.
struct TimelineAnalysisSpanMap {
    private struct Run {
        let range: Range<Int>
        let shift: Int
        var region: UUID? = nil
    }

    private struct Source: Hashable {
        let samples: UUID
        let layout: Data?
        let mono: Bool
        let stereoPan: Bool
        let trackGain: Double
        let clipGain: Double
        let pan: Double
    }

    private struct Piece {
        let source: Source
        let region: UUID
        let location: Range<Int>
        let offset: Int
        /// Fades retain their source coordinates when a region is split or trimmed.
        let flat: Range<Int>
    }

    private struct Projection {
        let tracks: [TimelineTrack]
        let duration: Int
        let stemFormat: TrackFormat?
        let masterGain: Double
        let masterInserts: [PluginInsert]
        let usesFullPrecision: Bool
        let identities: [TrackRenderIdentity]
        let solos: Set<UUID>

        init?(_ project: TimelineProject, track id: UUID?) {
            if let id {
                guard var track = project.tracks.first(where: { $0.id == id }) else { return nil }
                // AnalysisSource renders a selected track before its bus and
                // ignores solo. Keep that projection identical here.
                track.isolateOutput()
                solos = []
                tracks = [track]
                stemFormat = project.format(of: track)
                duration = track.duration
                masterGain = 0
                masterInserts = []
            } else {
                // A scoped stem omits the master chain and can include a muted track. The full mix projects only the
                // audible tracks and includes master gain and inserts.
                tracks = project.audibleTracks
                // Soloing a return can leave the same strips in the graph
                // but remove all their direct paths to the master.
                solos = Set(project.tracks.filter(\.solo).map(\.id))
                stemFormat = nil
                duration = project.duration
                masterGain = project.masterGainDB
                masterInserts = project.masterInserts.filter { !$0.bypassed }
            }
            // TimelineMixer preserves Float64 for a plain mix and uses Float32 for its processing graph.
            let automated = id == nil ? project.automatedMix : tracks.first?.automation?.active == true
            usesFullPrecision = !automated && masterGain == 0 && masterInserts.isEmpty && tracks.allSatisfy {
                $0.gainDB == 0 && $0.depth == 0 && $0.inserts.allSatisfy(\.bypassed)
                    && ($0.pan == 0 || (abs($0.pan) == 1 && project.format(of: $0) == .mono))
            }
            identities = tracks.map { TrackRenderIdentity($0, in: project) }
        }

        var needsWholeTrackContext: Bool {
            // A panned mono stem can change its output channel count when other regions become silent.
            // Source identity alone cannot prove that a sample at a new
            // position has the same envelope value or routing contribution.
            !masterInserts.isEmpty || identities.contains { !$0.inserts.isEmpty || $0.depth != 0 || $0.automation?.active == true }
                || (stemFormat == .mono && tracks.first?.pan != 0)
        }

        func sameRender(as other: Projection) -> Bool {
            duration == other.duration && solos == other.solos && masterGain == other.masterGain && masterInserts == other.masterInserts
                && identities == other.identities && tracks.elementsEqual(other.tracks) {
                    $0.id == $1.id && $0.gainDB == $1.gainDB && $0.pan == $1.pan && $0.usesStereoPan == $1.usesStereoPan
                }
        }

        func pieces(in project: TimelineProject) -> [Piece]? {
            var pieces: [Piece] = []
            for track in tracks {
                for region in track.regions {
                    guard let audio = project.assets[region.asset], region.start >= 0, region.source.lowerBound >= 0,
                          !region.source.isEmpty, region.source.upperBound <= audio.frameCount,
                          region.start <= Int.max - region.source.count else { return nil }
                    let key = Source(samples: audio.sampleIdentity, layout: audio.sourceFormat?.channelLayout,
                                     mono: track.format == .mono, stereoPan: track.usesStereoPan,
                                     trackGain: track.gainDB, clipGain: region.gainDB, pan: track.pan)
                    let lo = max(region.source.lowerBound, region.fadeInRange?.upperBound ?? region.source.lowerBound)
                    let hi = min(region.source.upperBound, region.fadeOutRange?.lowerBound ?? region.source.upperBound)
                    pieces.append(Piece(source: key, region: region.id, location: region.start..<region.end, offset: region.source.lowerBound,
                                        flat: lo..<max(lo, hi)))
                }
            }
            return pieces
        }
    }

    private let mappings: [Run]

    init(from previous: TimelineProject, to current: TimelineProject, track: UUID?) {
        // Only compare old and new project spans directly when their frame coordinates use the same
        // sample rate.
        guard previous.sampleRate == current.sampleRate,
              let old = Projection(previous, track: track), let new = Projection(current, track: track),
              old.stemFormat == new.stemFormat, old.masterGain == new.masterGain, old.usesFullPrecision == new.usesFullPrecision else { mappings = []; return }
        // An identical render can reuse every frame, including overlapping audio and processing tails. Any
        // render change falls back to a conservative map of isolated source spans.
        if old.sameRender(as: new) {
            mappings = [Run(range: 0..<old.duration, shift: 0)]
            return
        }
        guard !old.needsWholeTrackContext, !new.needsWholeTrackContext,
              let before = old.pieces(in: previous), let after = new.pieces(in: current) else { mappings = []; return }
        let oldCoverage = Self.isolated(before, duration: old.duration)
        let newCoverage = Self.isolated(after, duration: new.duration)
        // Index the new timeline by sample identity and render properties. Within each group keep only source
        // coordinates that lead to a single destination.
        let destinations = Dictionary(grouping: newCoverage.audio, by: \.source).mapValues(Self.uniqueSourceRuns)
        var matches: [Run] = []
        for (key, pieces) in Dictionary(grouping: oldCoverage.audio, by: \.source) {
            guard let runs = destinations[key] else { continue }
            let origins = Self.uniqueSourceRuns(pieces)
            for piece in pieces {
                let source = piece.offset..<(piece.offset + piece.location.count)
                // Convert between the old timeline and the source extent with this offset. The target run's offset
                // gives the new timeline location for the same source frames.
                let offset = piece.location.lowerBound - piece.offset
                func add(_ range: Range<Int>, _ target: Run) {
                    let start = range.lowerBound + offset
                    matches.append(Run(range: start..<(start + range.count), shift: target.shift - offset))
                }
                Self.intersections(source, with: runs) { range, target in
                    if piece.region == target.region {
                        add(range, target)
                    } else {
                        // A copied passage can have several old occurrences. Only its original clip,
                        // or an unambiguous source interval after a split, can supply this finding.
                        Self.intersections(range, with: origins) { unambiguous, _ in add(unambiguous, target) }
                    }
                }
            }
        }
        // Silence has no source identity to follow across moves. Preserve it only where both renders have a
        // gap at the same project frames.
        let gaps = newCoverage.gaps.map { Run(range: $0, shift: 0) }
        for gap in oldCoverage.gaps {
            Self.intersections(gap, with: gaps) { range, _ in matches.append(Run(range: range, shift: 0)) }
        }
        var merged: [Run] = []
        for run in matches.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            // Coalesce neighboring runs with the same translation so a finding can survive across a region split
            // when the rendered interval remains contiguous.
            if let last = merged.last, last.range.upperBound == run.range.lowerBound, last.shift == run.shift {
                merged[merged.count - 1] = Run(range: last.range.lowerBound..<run.range.upperBound, shift: run.shift)
            } else { merged.append(run) }
        }
        mappings = merged
    }

    func relocated(_ range: Range<Int>) -> Range<Int>? {
        guard !range.isEmpty, range.lowerBound >= 0 else { return nil }
        let next = Self.firstEnding(after: range.lowerBound, in: mappings)
        guard next < mappings.count else { return nil }
        let run = mappings[next]
        guard run.range.lowerBound <= range.lowerBound, run.range.upperBound >= range.upperBound else { return nil }
        return (range.lowerBound + run.shift)..<(range.upperBound + run.shift)
    }

    private static func uniqueSourceRuns(_ pieces: [Piece]) -> [Run] {
        let sources = pieces.map { $0.offset..<($0.offset + $0.location.count) }
        var runs: [Run] = []
        sweep(sources) { range, active in
            if active.count == 1, let index = active.first {
                let piece = pieces[index]
                runs.append(Run(range: range, shift: piece.location.lowerBound - piece.offset, region: piece.region))
            }
        }
        return runs
    }

    private static func isolated(_ pieces: [Piece], duration: Int) -> (audio: [Piece], gaps: [Range<Int>]) {
        var audio: [Piece] = [], gaps: [Range<Int>] = []
        var processed = 0
        sweep(pieces.map(\.location)) { interval, active in
            if processed == 0, interval.lowerBound > 0 { gaps.append(0..<interval.lowerBound) }
            processed = interval.upperBound
            if active.isEmpty { gaps.append(interval); return }
            guard active.count == 1, let index = active.first else { return }
            let piece = pieces[index]
            let offset = piece.offset + (interval.lowerBound - piece.location.lowerBound)
            // Project the interval into source coordinates and restrict it to the clip's flat portion. A fade
            // changes sample gain, and an overlapping region was already excluded.
            let safe = (offset..<(offset + interval.count)).clamped(to: piece.flat)
            guard !safe.isEmpty else { return }
            let start = interval.lowerBound + (safe.lowerBound - offset)
            audio.append(Piece(source: piece.source, region: piece.region, location: start..<(start + safe.count), offset: safe.lowerBound, flat: safe))
        }
        if processed < duration { gaps.append(processed..<duration) }
        return (audio, gaps)
    }

    /// Events with the same boundary are applied together before examining the next half-open interval.
    private static func sweep(_ ranges: [Range<Int>], visit: (Range<Int>, Set<Int>) -> Void) {
        var events: [(frame: Int, index: Int, begins: Bool)] = []
        for (index, interval) in ranges.enumerated() where !interval.isEmpty {
            events.append((interval.lowerBound, index, true))
            events.append((interval.upperBound, index, false))
        }
        events.sort { $0.frame < $1.frame }
        var start = events.first?.frame ?? 0
        var active = Set<Int>()
        for event in events {
            if start < event.frame { visit(start..<event.frame, active); start = event.frame }
            if event.begins { active.insert(event.index) } else { active.remove(event.index) }
        }
    }

    private static func intersections(_ range: Range<Int>, with runs: [Run], visit: (Range<Int>, Run) -> Void) {
        let first = firstEnding(after: range.lowerBound, in: runs)
        for run in runs[first...] {
            if run.range.lowerBound >= range.upperBound { break }
            visit(range.clamped(to: run.range), run)
        }
    }

    private static func firstEnding(after frame: Int, in runs: [Run]) -> Int {
        var lo = 0, hi = runs.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            // Ranges are half-open, so a run ending at the queried frame cannot contain it. Skip that run when
            // locating the first possible match.
            if runs[mid].range.upperBound <= frame { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
