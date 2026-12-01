import Darwin
import Foundation

struct ProjectPreviewSummary: Sendable {
    static let manifestFilename = "Project.json"
    static let listeningFilename = "Listening Preview.wav"
    static let maximumListeningBytes = 2 * 1024 * 1024

    private struct Manifest: Decodable {
        let version: Int
        let sampleRate: Double
        let tracks: [Track]
    }

    struct Track: Decodable, Sendable {
        let name: String
        let regions: [Region]
        let retainedEnd: Int?
        let combinedSources: [CombinedSource]?
    }

    struct CombinedSource: Decodable, Sendable {
        let track: Track
    }

    struct Region: Decodable, Sendable {
        let asset: UUID
        let start: Int
        let source: [Int]

        var end: Int? {
            guard start >= 0, source.count == 2, source[0] >= 0, source[1] > source[0] else { return nil }
            let (value, overflow) = start.addingReportingOverflow(source[1] - source[0])
            return overflow ? nil : value
        }
    }

    let title: String
    let sampleRate: Double
    let frames: Int
    let tracks: [Track]
    let clipCount: Int
    let missingMediaCount: Int
    let listeningAudio: Data?

    var duration: Double { Double(frames) / sampleRate }

    @concurrent static func preview(at package: URL) async throws -> Self {
        try read(from: package, includeAudio: true)
    }

    static func read(from package: URL, includeAudio: Bool = false) throws -> Self {
        let scoped = package.startAccessingSecurityScopedResource()
        defer { if scoped { package.stopAccessingSecurityScopedResource() } }
        let directory = open(package.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(directory) }
        let data = try content(manifestFilename, in: directory, maximum: 32 * 1024 * 1024)
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        guard (1...2).contains(manifest.version), manifest.sampleRate.isFinite,
              (1...768_000).contains(manifest.sampleRate) else { throw CocoaError(.fileReadCorruptFile) }

        var assets = Set<UUID>()
        var end = 0
        var clipCount = 0
        // Combined-source tracks contribute media references but do not add duration or clips to
        // the visible arrangement.
        var stack = manifest.tracks.map { (track: $0, countsForTimeline: true) }
        while let item = stack.popLast() {
            let track = item.track
            guard track.retainedEnd.map({ $0 >= 0 }) ?? true else { throw CocoaError(.fileReadCorruptFile) }
            if item.countsForTimeline {
                end = max(end, track.retainedEnd ?? 0)
                clipCount += track.regions.count
            }
            for region in track.regions {
                guard let finish = region.end else { throw CocoaError(.fileReadCorruptFile) }
                if item.countsForTimeline { end = max(end, finish) }
                assets.insert(region.asset)
            }
            stack.append(contentsOf: (track.combinedSources ?? []).map { ($0.track, false) })
        }

        let media = openat(directory, "Media", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        defer { if media >= 0 { close(media) } }
        let missing = assets.reduce(0) { total, asset in
            var info = stat()
            let name = asset.uuidString + ".caf"
            let available = media >= 0 && fstatat(media, name, &info, AT_SYMLINK_NOFOLLOW) == 0 &&
                info.st_mode & S_IFMT == S_IFREG && info.st_size > 0
            return total + (available ? 0 : 1)
        }
        let sound = includeAudio ? try? content(listeningFilename, in: directory, maximum: maximumListeningBytes) : nil
        return .init(title: package.deletingPathExtension().lastPathComponent, sampleRate: manifest.sampleRate,
                     frames: end, tracks: manifest.tracks, clipCount: clipCount, missingMediaCount: missing, listeningAudio: sound)
    }

    private static func content(_ name: String, in directory: Int32, maximum: Int) throws -> Data {
        // Read the package member relative to its open directory and reject symlinks. The size
        // check below bounds Quick Look's allocation.
        let fd = openat(directory, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= maximum else { throw CocoaError(.fileReadCorruptFile) }
        let data = try file.read(upToCount: Int(info.st_size))
        guard let data, data.count == Int(info.st_size) else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }
}
