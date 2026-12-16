import Darwin
import Foundation

enum ExportCollision: String, Codable, CaseIterable, Sendable {
    case number = "Number"
    case skip = "Skip"
    case stop = "Stop"
    case replace = "Replace after confirmation"
}

struct ExportReview: Sendable {
    enum Status: String, Sendable {
        case ready = "Ready"
        case numbered = "Numbered"
        case replacing = "Replace"
        case skipped = "Skipped"
        case blocked = "Conflict"
        case incompatible = "Encoder settings need attention"
        var writes: Bool { self == .ready || self == .numbered || self == .replacing }
    }

    /// Consent is specific to the reviewed directory entry. Renaming on
    /// the same volume preserves the modification date and file identity.
    struct Replacement: Equatable, Sendable {
        let path: String
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds: time_t
        let nanos: Int

        init?(path: String, info: stat) {
            guard info.st_mode & S_IFMT == S_IFREG else { return nil }
            self.path = path
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }

        func matches(parent: Int32, name: String) -> Bool {
            var info = stat()
            guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
            return self == Self(path: path, info: info)
        }
    }

    struct Row: Identifiable, Sendable {
        let id: Int
        let file: ExportPlan.File
        var url: URL
        let status: Status
        let issue: String?
        var replacement: Replacement?
        var outcome: ExportOutcome?
        var relativePath: String {
            if outcome != nil { return url.pathComponents.suffix(file.components.count).joined(separator: "/") }
            return file.relativePath
        }

        func target(in options: [AudioEncoding: DeliverySpecification], verify: Bool) -> String {
            let requirement = outcome == nil ? (verify ? options[file.settings.encoding] : nil) : outcome?.target
            guard let requirement else { return "Verification off" }
            return requirement.hasTarget ? requirement.summary : "Check format, duration and markers"
        }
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
    private(set) var rows: [Row]
    var replacements: [Replacement] { rows.compactMap(\.replacement) }
    var readyCount: Int { rows.filter(\.status.writes).count }
    var completed: Bool { rows.first?.outcome != nil }
    var canWrite: Bool { !completed && readyCount > 0 && !rows.contains { $0.status == .blocked || $0.status == .incompatible } }

    func published(_ outputs: [ExportWriter.Output], specifications: [AudioEncoding: DeliverySpecification]?,
                   reports: [DeliveryVerification.Report]) -> Self {
        var result = self
        let byURL = Dictionary(reports.map { ($0.url, $0) }, uniquingKeysWith: { _, newer in newer })
        for (index, output) in outputs.enumerated() where rows.indices.contains(index) {
            let codec = rows[index].file.settings.encoding
            result.rows[index].url = output.url
            result.rows[index].outcome = ExportOutcome(output: output, target: specifications?[codec], report: byURL[output.url])
        }
        return result
    }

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
                var replacement: Replacement?
                if present || claimed.contains(key) {
                    switch collision {
                    case .number:
                        try Task.checkCancellation()
                        number += 1
                        status = .numbered
                        continue
                    case .skip: status = .skipped
                    case .stop: status = .blocked
                    case .replace:
                        // Never let two outputs overwrite each other or
                        // follow a link to a file outside the chosen folder.
                        if present, !claimed.contains(key),
                           !plan.protectedFiles.contains(.init(device: info.st_dev, inode: info.st_ino)) {
                            replacement = Replacement(path: path.joined(separator: "/"), info: info)
                        }
                        status = replacement == nil ? .blocked : .replacing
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
                rows.append(Row(id: index, file: resolved, url: url, status: issue == nil ? status : .incompatible, issue: issue, replacement: replacement))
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
        let count: String
        if completed {
            let written = rows.filter { $0.outcome?.output.skipped == false }.count
            count = "\(written) of \(rows.count) output files written"
        } else {
            count = canWrite ? "\(readyCount) of \(rows.count) output files to write" : "\(rows.count) output files reviewed"
        }
        let label = plan.scope == .sound && plan.interval.time != .entire ? "Waveform" : plan.scope.rawValue
        var parts = [label, range, count,
                     formats.map(\.exportName).joined(separator: ", "), folder.path(percentEncoded: false)]
        for state in [Status.numbered, .replacing, .skipped, .blocked] {
            let count = rows.filter { $0.status == state }.count
            if count > 0 { parts.append("\(count) \(state.rawValue.lowercased())") }
        }
        var issues = Set<String>()
        for row in rows {
            if let issue = row.issue, issues.insert(issue).inserted { parts.append(issue) }
        }
        if !canWrite && !completed { parts.append("Export is unavailable") }
        return parts.joined(separator: ". ")
    }
}

extension ExportPlan {
    /// Only reject combinations whose incompatibility is known without rendering a track or opening a codec.
    func encoderIssue(for file: File) -> String? { encoderProblem(for: file)?.message }

    func encoderProblem(for file: File) -> (message: String, correction: ExportCorrection)? {
        let options = file.settings
        if let issue = metadata[options.encoding]?.issue { return (issue, .metadata) }
        let inputChannels: Int
        switch source {
        case .waveform(let clip, _, let selected): inputChannels = items[file.itemIndex].selectedChannels ? selected.count : clip.channelCount
        case .timeline: inputChannels = 2
        }
        if options.channels == 2, let routes = options.stereoRouting,
           routes.count != inputChannels || inputChannels < 2 {
            return ("Check the channel mapping in " + options.encoding.exportName + ". This source has a different channel count.", .channels)
        }
        let channels = options.channels == 0 ? inputChannels : options.channels
        let rate = options.sampleRate == 0 ? source.rate : Double(options.sampleRate)
        switch options.encoding {
        case .mp3:
            if channels > 2 { return ("MP3 requires mono or stereo. Choose a channel layout in the MP3 settings.", .channels) }
            if !options.sampleRates.contains(where: { Double($0) == rate }) { return ("Choose a supported MP3 sample rate.", .rate) }
        case .opus, .vorbis:
            if channels > 8 { return (options.encoding.exportName + " supports up to eight channels. Choose mono or stereo.", .channels) }
            if Int32(exactly: rate) == nil || !(8_000...192_000).contains(rate) { return (options.encoding.exportName + " needs an input rate between 8 and 192 kHz.", .rate) }
        case .flac:
            if channels > 8 { return ("FLAC supports up to eight channels. Choose mono or stereo.", .channels) }
            if UInt32(exactly: rate) == nil || !(1...655_350).contains(rate) { return ("Choose a supported FLAC sample rate.", .rate) }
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
        if rate != source.rate {
            let quality = options.encoding == .opus && options.sampleRate == 0
                ? "Opus converter" : (options.conversionQuality ?? .maximum).rawValue.lowercased() + " quality"
            fields.append("Resample from " + source.rate.formatted() + " Hz at " + quality)
        }
        if !options.sampleTypes.isEmpty {
            let floating = [.wave, .aiff].contains(options.encoding) ? options.floatDepth(for: sourceType ?? .empty) : nil
            if let floating { fields.append("\(floating)-bit float") }
            else {
                fields.append("\(options.integerDepth(for: sourceType ?? .empty))-bit integer")
                if options.dither {
                    let applied = options.shouldDither(sourceType ?? .empty, bits: options.integerDepth(for: sourceType ?? .empty))
                    fields.append(applied ? "TPDF dither" : "Unchanged precision, no dither")
                }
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
        if let include = options.includePrivateTags { fields.append(include ? "Keep private tags where supported" : "Omit private tags") }
        fields += metadata[options.encoding]?.warnings ?? []
        return fields.joined(separator: ", ")
    }

    private static func channels(_ count: Int) -> String {
        if count == 1 { return "Mono" }
        if count == 2 { return "Stereo" }
        return "\(count) channels"
    }
}
