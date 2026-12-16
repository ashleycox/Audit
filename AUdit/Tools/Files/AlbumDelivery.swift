import Darwin
import Foundation

extension AlbumSequence {
    struct Delivery: Sendable {
        var title: String
        var archive: AudioClip?
        var listening: AudioEncoding?
        var separateTracks: Bool
        var specifications: [AudioEncoding: DeliverySpecification]

        struct Outcome: Sendable {
            let url: URL
            let warnings: Int
        }

        /// Stage the complete delivery alongside the requested directory.
        /// On cancellation, disk failure, or an unreadable result even the
        /// partial album is kept out of the user's destination.
        @concurrent func write(_ draft: AlbumSequence, to folder: URL) async throws -> Outcome {
            let name = ExportPlan.clean(title)
            guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 200 else {
                throw ToolFailure.problem("Use a short album name.")
            }
            let access = folder.startAccessingSecurityScopedResource()
            defer { if access { folder.stopAccessingSecurityScopedResource() } }
            let fm = FileManager.default
            let destination = folder.appending(path: name, directoryHint: .isDirectory)
            let stage = folder.appending(path: "." + UUID().uuidString, directoryHint: .isDirectory)
            try fm.createDirectory(at: stage, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: stage) }
            let side = try await draft.assemble()
            var report = ["Album " + title, "Playback duration in frames \(side.audio.frameCount)",
                          "Speed correction ratio \(draft.speedRatio)", draft.measurement ?? "No test tone measured.", ""]
            for (index, track) in side.titles.enumerated() {
                let settings = draft.tracks[index]
                report.append("\(index + 1). \(track.name) · \(track.frames.lowerBound)..<\(track.frames.upperBound) · gap \(settings.gap) frames · gain \(settings.gain) dB")
            }
            try AlbumExchange.labels(side).write(to: stage.appending(path: "Regions.txt"), atomically: true, encoding: .utf8)
            var flags = 0
            if let cue = AlbumExchange.cue(side) {
                try cue.write(to: stage.appending(path: "Master.cue"), atomically: true, encoding: .utf8)
            } else {
                flags += 1
                report.append("CUE omitted. Check for more than 99 titles, a start beyond 99 minutes or starts less than a CD frame apart. Use Regions.txt for exact positions.")
            }

            func encode(_ audio: AudioClip, name: String, format: AudioEncoding) async throws -> [String] {
                try Task.checkCancellation()
                var options = EncoderSettings(encoding: format)
                if format == .wave { options.sampleType = .float64 }
                let plan = try ExportPlan(source: .waveform(audio, 0..<0, Array(0..<audio.channelCount)),
                                          scope: .sound, documentName: name, pattern: "{project_name}", settings: [options])
                let file = stage.appending(path: name + "." + format.fileExtension)
                let output = try await ExportWriter.writeSingle(plan, to: file)
                guard let expected = output.verification else { throw AudioEditError.unreadableAudio }
                let specification = specifications[format] ?? .init()
                let checked = try await DeliveryVerification.inspect(file, accessURL: stage, expectation: expected, specification: specification)
                guard let reading = checked.reading else {
                    throw ToolFailure.problem(file.lastPathComponent + " could not be verified. " + (checked.findings.first?.message ?? "Check the destination."))
                }
                func level(_ value: Double?) -> String { value.map(DeliveryVerification.level) ?? "unavailable" }
                var lines = ["", file.lastPathComponent + " · " + checked.status,
                             "\(reading.frames) frames · \(reading.rate) Hz · \(reading.channels) channels · \(reading.markerCount ?? 0) markers",
                             "Integrated \(level(reading.loudness)) LUFS · true peak \(level(reading.truePeak?.decibels)) dBTP at frame \(reading.truePeak?.frame ?? 0)",
                             "Target \(level(specification.loudnessTarget)) LUFS · tolerance \(specification.loudnessTolerance) LU · ceiling \(level(specification.maximumTruePeak)) dBTP"]
                if checked.expectation.format.channels > 2, checked.expectation.format.speakers == nil {
                    lines.append("Review · Speaker roles unspecified. Confirm the channel order before delivery.")
                }
                for issue in checked.findings {
                    let location = issue.frame.map { "Frame \($0). " } ?? ""
                    lines.append("Review · " + location + issue.message)
                }
                return lines
            }
            if let archive {
                report += try await encode(archive, name: "Original Transfer", format: .wave)
            }
            report += try await encode(side.audio, name: "Master", format: .wave)
            if let listening {
                report += try await encode(side.audio, name: "Listening Copy", format: listening)
            }
            if separateTracks {
                for (i, title) in side.titles.enumerated() {
                    let name = String(format: "%03d ", i + 1) + ExportPlan.clean(title.name)
                    var audio = side.audio.sliced(title.frames)
                    audio.cuePoints = [.init(frame: 0, name: title.name)]
                    report += try await encode(audio, name: name, format: .wave)
                }
            }
            flags += report.filter { $0.hasPrefix("Review · ") }.count
            try report.joined(separator: "\n").write(to: stage.appending(path: "Delivery.txt"), atomically: true, encoding: .utf8)
            try Task.checkCancellation()
            let status = stage.withUnsafeFileSystemRepresentation { from in
                destination.withUnsafeFileSystemRepresentation { to in
                    renameatx_np(AT_FDCWD, from!, AT_FDCWD, to!, UInt32(RENAME_EXCL))
                }
            }
            guard status == 0 else {
                if errno == EEXIST { throw ToolFailure.problem("An album with that name already exists. Choose a new name.") }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return Outcome(url: destination, warnings: flags)
        }
    }
}
