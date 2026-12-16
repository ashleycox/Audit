import Darwin
import Foundation

enum ExportCollision: String, CaseIterable, Sendable {
    case number = "Number"
    case skip = "Skip"
    case stop = "Stop"
}

struct ExportReview: Sendable {
    enum Status: String, Sendable {
        case ready = "Ready"
        case numbered = "Numbered"
        case skipped = "Skipped"
        case blocked = "Conflict"
        case incompatible = "Encoder settings need attention"
        var writes: Bool { self == .ready || self == .numbered }
    }

    struct Row: Identifiable, Sendable {
        let id: Int
        let file: ExportPlan.File
        let url: URL
        let status: Status
        let issue: String?
        var relativePath: String { file.relativePath }
    }

    struct DirectoryID: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        init(fd: Int32) throws {
            var info = stat()
            guard fstat(fd, &info) == 0 else { throw POSIXError(.EIO) }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    let folder: URL
    let directoryID: DirectoryID
    let rows: [Row]
    var readyCount: Int { rows.filter(\.status.writes).count }
    var canWrite: Bool { readyCount > 0 && !rows.contains { $0.status == .blocked || $0.status == .incompatible } }

    @concurrent static func inspect(_ plan: ExportPlan, folder: URL, collision: ExportCollision) async throws -> Self {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let root = open(folder.resolvingSymlinksInPath().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { throw ToolFailure.problem("The output directory is unavailable. Choose its current location.") }
        defer { close(root) }
        return try inspect(plan, folder: folder, root: root, collision: collision)
    }

    // Use the planned relative paths to check naming conflicts and encoder suitability before
    // rendering anything. The writer runs this review again at export time.
    static func inspect(_ plan: ExportPlan, folder: URL, root: Int32, collision: ExportCollision) throws -> Self {
        var rows: [Row] = []
        var claimed = Set<String>()
        var lastNumber: [String: Int] = [:]
        var folders: [[String]: Int32] = [:]
        defer { for fd in folders.values where fd >= 0 { close(fd) } }
        guard faccessat(root, ".", W_OK | X_OK, 0) == 0 else {
            throw ToolFailure.problem("The output directory is read-only. Choose a writable directory.")
        }
        for (index, file) in plan.files.enumerated() {
            try Task.checkCancellation()
            let foldersInPath = Array(file.components.dropLast())
            var fd = root
            var parts: [String] = []
            for part in foldersInPath {
                parts.append(part)
                guard fd >= 0 else { break }
                // Use one descriptor per discovered path. A cached missing folder is also useful
                // because no deeper file can already exist there.
                if let cached = folders[parts] { fd = cached; continue }
                let child = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                if child < 0, errno != ENOENT { throw ToolFailure.problem("The output folder ‘" + parts.joined(separator: "/") + "’ is unavailable or is a symbolic link.") }
                if child >= 0, faccessat(child, ".", W_OK | X_OK, 0) != 0 {
                    close(child)
                    throw ToolFailure.problem("The output folder ‘" + parts.joined(separator: "/") + "’ is read-only.")
                }
                folders[parts] = child
                fd = child
            }
            let family = (foldersInPath + [file.baseName + "." + file.settings.encoding.fileExtension]).joined(separator: "/").precomposedStringWithCanonicalMapping.lowercased()
            var number = collision == .number ? lastNumber[family, default: 0] + 1 : 1
            var status: Status = number == 1 ? .ready : .numbered
            while true {
                let name = ExportPlan.File.name(base: file.baseName, number: number, encoding: file.settings.encoding)
                let path = foldersInPath + [name]
                let key = path.joined(separator: "/").precomposedStringWithCanonicalMapping.lowercased()
                var info = stat()
                let present = fd >= 0 && fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0
                if fd >= 0, !present, errno != ENOENT { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
                if present || claimed.contains(key) {
                    switch collision {
                    case .number:
                        try Task.checkCancellation()
                        number += 1
                        status = .numbered
                        continue
                    case .skip: status = .skipped
                    case .stop: status = .blocked
                    }
                }
                if collision == .number { lastNumber[family] = number }
                claimed.insert(key)
                let resolved = ExportPlan.File(itemIndex: file.itemIndex, components: path, baseName: file.baseName,
                                               number: number, settings: file.settings)
                let url = path.reduce(folder) { $0.appending(path: $1) }
                // Only ask whether the encoder can write rows that could actually be exported under
                // the chosen collision policy.
                let issue = status.writes ? plan.encoderIssue(for: resolved) : nil
                rows.append(Row(id: index, file: resolved, url: url, status: issue == nil ? status : .incompatible, issue: issue))
                break
            }
        }
        return try Self(folder: folder, directoryID: .init(fd: root), rows: rows)
    }

    func summary(for plan: ExportPlan) -> String {
        let formats = AudioEncoding.allCases.filter { codec in rows.contains { $0.file.settings.encoding == codec } }
        let range: String
        let first = plan.items.first
        let frames = first?.range.map { ", frames \($0.lowerBound.formatted()) to \($0.upperBound.formatted())" } ?? ""
        switch plan.interval.time {
        case .entire:
            range = plan.scope == .stems && plan.interval.padStems ? "Whole duration, common end at frame \(plan.source.duration.formatted())" : "Whole duration"
        case .brackets: range = "Between brackets" + frames
        case .cues: range = plan.interval.eachInterval ? "Each consecutive marker interval" : "Between markers, from " + (first?.cueName ?? "") + frames
        case .namedRanges:
            let count = Set(plan.items.map(\.cueNumber)).count
            range = count == 1 ? "Named range, " + (first?.cueName ?? "") + frames : "\(count) named ranges"
        }
        let count = canWrite ? "\(readyCount) of \(rows.count) output files to write" : "\(rows.count) output files reviewed"
        var parts = [plan.scope.rawValue, range, count,
                     formats.map(\.exportName).joined(separator: ", "), folder.path(percentEncoded: false)]
        for state in [Status.numbered, .skipped, .blocked] {
            let count = rows.filter { $0.status == state }.count
            if count > 0 { parts.append("\(count) \(state.rawValue.lowercased())") }
        }
        var issues = Set<String>()
        for row in rows {
            if let issue = row.issue, issues.insert(issue).inserted { parts.append(issue) }
        }
        if !canWrite { parts.append("Export is unavailable") }
        return parts.joined(separator: ". ")
    }
}

extension ExportPlan {
    /// Only reject combinations whose incompatibility is known without rendering a track or opening a codec.
    func encoderIssue(for file: File) -> String? {
        let options = file.settings
        let inputChannels: Int
        switch source {
        case .waveform(let clip, _, let selected): inputChannels = items[file.itemIndex].selectedChannels ? selected.count : clip.channelCount
        case .timeline: inputChannels = 2
        }
        let channels = options.channels == 0 ? inputChannels : options.channels
        let rate = options.sampleRate == 0 ? source.rate : Double(options.sampleRate)
        switch options.encoding {
        case .mp3:
            if channels > 2 { return "MP3 requires mono or stereo. Choose a channel layout in the MP3 settings." }
            if !options.sampleRates.contains(where: { Double($0) == rate }) { return "Choose a supported MP3 sample rate." }
        case .opus, .vorbis:
            if channels > 8 { return options.encoding.exportName + " supports up to eight channels. Choose mono or stereo." }
            if Int32(exactly: rate) == nil || !(8_000...192_000).contains(rate) { return options.encoding.exportName + " needs an input rate between 8 and 192 kHz." }
        case .flac:
            if channels > 8 { return "FLAC supports up to eight channels. Choose mono or stereo." }
            if UInt32(exactly: rate) == nil || !(1...655_350).contains(rate) { return "Choose a supported FLAC sample rate." }
        default: break
        }
        return nil
    }

    func settingsDescription(for file: File) -> String {
        let options = file.settings, item = items[file.itemIndex]
        let rate = options.encoding == .opus ? 48_000.0 : (options.sampleRate == 0 ? source.rate : Double(options.sampleRate))
        let channels: String
        var sourceType: AudioClip?
        if case .waveform(let clip, _, let selected) = source {
            sourceType = clip
            channels = Self.channels(options.channels == 0 ? (item.selectedChannels ? selected.count : clip.channelCount) : options.channels)
        } else if options.channels > 0 { channels = Self.channels(options.channels) }
        else if case .timeline(let project, _, _) = source, let id = item.track, let track = project.tracks.first(where: { $0.id == id }), project.format(of: track) == .mono {
            channels = "Mono if both rendered sides match, otherwise stereo"
        } else { channels = "Stereo" }
        var fields = [options.encoding.displayName, "\(rate.formatted()) Hz", channels]
        if !options.sampleTypes.isEmpty {
            let floating = [.wave, .aiff].contains(options.encoding) ? options.floatDepth(for: sourceType ?? .empty) : nil
            if let floating { fields.append("\(floating)-bit float") }
            else {
                fields.append("\(options.integerDepth(for: sourceType ?? .empty))-bit integer")
                if options.dither { fields.append("Dither on precision reduction") }
            }
        }
        if options.channels == 2, let routes = options.stereoRouting {
            fields.append("Routing " + routes.enumerated().map { "\($0.offset + 1) \($0.element.rawValue)" }.joined(separator: ", "))
        }
        let bitrate = options.bitrate > 0 ? (Double(options.bitrate) / 1000).formatted() + " kbps" : "Automatic bitrate"
        switch options.encoding {
        case .flac: fields.append("Compression \(options.flacCompression)")
        case .mp3: fields += [options.mp3Mode.rawValue, options.mp3Mode == .variable ? "Quality \(options.mp3Quality)" : (options.bitrate == 0 ? "128 kbps" : bitrate)]
        case .aac:
            let quality = [0: "minimum", 32: "low", 64: "medium", 96: "high", 127: "maximum"]
            fields += [bitrate, "Encoder quality " + (quality[options.aacQuality] ?? options.aacQuality.formatted())]
        case .opus: fields.append(bitrate)
        case .vorbis: fields.append(options.bitrate > 0 ? bitrate : "Quality \((Double(options.vorbisQuality) / 10).formatted())")
        default: break
        }
        fields += [options.includeTags ? "Include tags" : "Omit tags", options.includeArtwork ? "Include artwork" : "Omit artwork"]
        if [.wave, .aiff, .flac, .aac, .alac, .mp3].contains(options.encoding) { fields.append(options.includeCues ? "Include markers" : "Omit markers") }
        return fields.joined(separator: ", ")
    }

    private static func channels(_ count: Int) -> String {
        if count == 1 { return "Mono" }
        if count == 2 { return "Stereo" }
        return "\(count) channels"
    }
}
