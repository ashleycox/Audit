import AVFAudio
import Foundation

/// One decision per original source, even when a dozen trims refer to it.
/// Identical basenames in different locations remain distinct requirements.
struct MediaReview: Sendable {
    struct Source: Identifiable, Sendable {
        let id: URL
        var asset: UUID?
        var clips: [String]
        var minimum: Int
        var length: Int?
        var channels: Set<Int>
        var map: Set<Int>
        var needsDry = false
        var candidates: [Candidate] = []
        var chosen: URL?
        var confirmed = false
        var needsConfirmation = false

        var selected: Candidate? { candidates.first { $0.url == chosen && $0.issue == nil } }
        var status: String {
            if selected != nil { return confirmed ? "Selected" : "Matched" }
            if candidates.isEmpty { return "Missing" }
            if candidates.allSatisfy({ $0.issue != nil }) { return "No suitable file" }
            return "Choose a file"
        }

        /// The declared full length can be advisory in external interchange
        /// files. Always reject a short trim. Require explicit confirmation
        /// for a different full length, and exact length in a native project.
        func problem(frames: Int, count: Int) -> String? {
            if frames < minimum { return "Too short by \((minimum - frames).formatted()) project frames." }
            if asset != nil, let length, frames != length { return "Expected \(length.formatted()) project frames." }
            if !channels.isEmpty, channels != [count] {
                return "Expected \(channels.sorted().map(String.init).joined(separator: " or ")) channels."
            }
            if !map.allSatisfy({ (0..<count).contains($0) }) { return "A requested source channel is missing." }
            return nil
        }

        mutating func choose(_ url: URL) {
            guard candidates.contains(where: { $0.url == url && $0.issue == nil }) else { return }
            chosen = url
            confirmed = true
            needsConfirmation = false
        }
    }

    struct Candidate: Identifiable, Sendable {
        var id: URL { url }
        let url: URL
        var identity: AudioFiles.WrittenFileIdentity?
        var dry: AudioFiles.WrittenFileIdentity?
        var frames: Int?
        var detail = ""
        var issue: String?

        func check() throws {
            guard let identity, identity == (try? AudioFiles.WrittenFileIdentity(at: url)),
                  dry == nil || dry == (try? AudioFiles.WrittenFileIdentity(at: url.appendingPathExtension("dry.caf"))) else {
                throw TimelineFailure.invalid("“\(url.lastPathComponent)” changed. Check Media again before opening it.")
            }
        }
    }

    let rate: Double
    var sources: [Source]
    var unresolved: Int { sources.count { $0.selected == nil } }
    var ready: Bool { !sources.isEmpty && unresolved == 0 }

    init(_ timeline: ExchangeTimeline) throws {
        rate = Double(timeline.rate)
        guard (1...768_000).contains(timeline.rate) else { throw AudioEditError.invalidFormat }
        let groups = Dictionary(grouping: timeline.lanes.flatMap(\.clips)) { $0.url.standardizedFileURL }
        sources = try groups.keys.sorted(by: { $0.path < $1.path }).map { url in
            let clips = groups[url] ?? []
            guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
                  clips.allSatisfy({ $0.source >= 0 && $0.duration > 0 && $0.source <= Int.max - $0.duration }) else {
                throw AudioEditError.invalidRange
            }
            let end = clips.map { $0.source + $0.duration }.max() ?? 0
            return Source(id: url, clips: clips.map(\.title), minimum: end,
                          length: clips.map(\.available).filter { $0 > 0 }.max(),
                          channels: Set(clips.map(\.channels).filter { $0 > 0 }), map: Set(clips.flatMap(\.channelMap)))
        }
    }

    init(_ project: TimelineProject) {
        rate = project.sampleRate
        let regions = Dictionary(grouping: project.mediaTracks.flatMap(\.regions), by: \.asset)
        sources = project.missingMedia.map { id, spec in
            let uses = regions[id] ?? []
            return Source(id: URL(filePath: "/Media/" + id.uuidString + ".caf"), asset: id, clips: uses.map(\.name),
                          minimum: uses.map(\.source.upperBound).max() ?? 0, length: spec.frames,
                          channels: Set([spec.channels].compactMap { $0 }), map: [], needsDry: spec.rack != nil)
        }.sorted { $0.id.path < $1.id.path }
    }

    /// Index only requested names. Don't follow directory symlinks or descend
    /// into other packages when searching an explicitly chosen directory.
    @concurrent func checking(beside file: URL? = nil, folder: URL? = nil,
                              replacement: (source: URL, url: URL)? = nil) async throws -> Self {
        let manager = FileManager.default
        var review = self
        let groups = Dictionary(grouping: sources) { $0.id.lastPathComponent.lowercased() }
        var byName: [String: Set<URL>] = [:]
        if let folder {
            guard let enumerator = manager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                       options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
                throw CocoaError(.fileReadNoPermission)
            }
            while let url = enumerator.nextObject() as? URL {
                try Task.checkCancellation()
                let key = url.lastPathComponent.lowercased()
                if groups[key] != nil { byName[key, default: []].insert(url.standardizedFileURL) }
            }
        }

        for i in sources.indices {
            try Task.checkCancellation()
            var row = sources[i]
            if let replacement, replacement.source != row.id { continue }
            let key = row.id.lastPathComponent.lowercased()
            var urls = Set(row.candidates.map(\.url))
            if row.asset == nil {
                urls.insert(row.id)
                if let file {
                    urls.insert(file.deletingLastPathComponent().appending(path: "Media").appending(path: row.id.lastPathComponent).standardizedFileURL)
                }
            }
            urls.formUnion(byName[key] ?? [])
            if let replacement { urls.insert(replacement.url.standardizedFileURL) }
            row.candidates = []
            for url in urls.sorted(by: { $0.path < $1.path }) {
                try Task.checkCancellation()
                guard manager.fileExists(atPath: url.path) else { continue }
                var candidate = Candidate(url: url)
                do {
                    candidate.identity = try AudioFiles.WrittenFileIdentity(at: url)
                    let header = try header(of: url)
                    let frames = try ExchangeTimeline.frames(Double(header.frames) * rate / header.rate)
                    candidate.frames = frames
                    candidate.detail = "\(header.frames.formatted()) frames · \(header.channels) ch · \(header.rate.formatted()) Hz"
                    if header.rate != rate { candidate.detail += " → \(rate.formatted()) Hz, about \(frames.formatted()) frames" }
                    candidate.issue = row.problem(frames: frames, count: header.channels)
                    if row.needsDry {
                        let dry = url.appendingPathExtension("dry.caf")
                        guard let revision = try? AudioFiles.WrittenFileIdentity(at: dry) else {
                            throw TimelineFailure.invalid("The rack also needs \(dry.lastPathComponent).")
                        }
                        candidate.dry = revision
                    }
                    try candidate.check()
                } catch is CancellationError { throw CancellationError() }
                catch { candidate.issue = error.localizedDescription }
                row.candidates.append(candidate)
            }
            let previous = sources[i].selected
            row.chosen = nil
            row.confirmed = false
            if let previous, let current = row.candidates.first(where: { $0.url == previous.url }),
               current.identity == previous.identity, current.dry == previous.dry, current.issue == nil,
               sources[i].confirmed || row.candidates.count == 1 {
                row.chosen = current.url
                row.confirmed = sources[i].confirmed
            } else if previous != nil {
                // A changed file or second copy needs a fresh choice, even
                // after repeated requests to rescan the same directory.
                row.needsConfirmation = true
            } else if !row.needsConfirmation, row.candidates.count == 1, let only = row.candidates.first,
                      only.issue == nil, row.length == nil || only.frames == row.length,
                      only.url == row.id || groups[key]?.count == 1 {
                row.chosen = only.url
            }
            if let replacement { row.choose(replacement.url.standardizedFileURL) }
            review.sources[i] = row
        }
        return review
    }

    /// Many assets can be checked from the file header alone. Keep AUdit's
    /// additional decoders available for containers AVAudioFile cannot read.
    private func header(of url: URL) throws -> (frames: Int, channels: Int, rate: Double) {
        if let file = try? AVAudioFile(forReading: url), let length = Int(exactly: file.length), length > 0 {
            return (length, Int(file.processingFormat.channelCount), file.processingFormat.sampleRate)
        }
        let clip = try AudioFiles.read(url)
        return (clip.frameCount, clip.channelCount, clip.sampleRate)
    }
}
