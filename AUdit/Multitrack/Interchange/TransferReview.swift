import Foundation

extension ProjectInterchange {
    static let rates = [32000, 44100, 48000, 88200, 96000, 176400, 192000]

    /// Hold all edit decisions on the project clock until the file boundary.
    /// Converting both ends instead of accumulating rounded durations keeps
    /// adjoining clips contiguous at a different exchange rate.
    struct Clock: Sendable {
        let source: Double
        let rate: Int

        init(source: Double, requested: Int) throws {
            guard source.isFinite, (1...768000).contains(source),
                  let result = requested == 0 ? Int(exactly: source) : requested,
                  (1...768000).contains(result) else { throw AudioEditError.invalidFormat }
            self.source = source
            rate = result
        }

        func frame(_ frame: Int) throws -> Int {
            try ExchangeTimeline.frames(Double(frame) * Double(rate) / source)
        }

        func length(_ range: Range<Int>) throws -> Int {
            try frame(range.upperBound) - frame(range.lowerBound)
        }
    }

    /// Nil is an explicit whole-file request. Zero is a real trim and must
    /// never be treated as nil. Use the same calculation for review and write.
    static func sourceRange(_ range: Range<Int>, frames: Int, handles: Int?) -> Range<Int> {
        let padding = min(max(0, handles ?? frames), frames)
        return (range.lowerBound - min(range.lowerBound, padding))..<(range.upperBound + min(frames - range.upperBound, padding))
    }

    struct Review: Sendable {
        var files = 0
        var lines: [String] = []
        var containsPrivateAudio = false
        var issue: String?
        var summary: String { files == 1 ? "1 audio file" : "\(files) audio files" }
    }

    static func review(_ project: TimelineProject, render: Render, handles: Int?, rate: Int = 0) -> Review {
        var result = Review()
        do {
            try project.validate()
            let clock = try Clock(source: project.sampleRate, requested: rate)
            let audible = Set(project.audibleTracks.map(\.id))
            let active = Set(project.tracks.flatMap { $0.regions.map(\.asset) })
            let omitted = project.referencedMedia.subtracting(active).count
            var files = [UUID: (index: Int, frames: Int)]()
            let length = try clock.frame(project.duration)
            let master = project.masterInserts.filter { !$0.bypassed }.map(\.descriptor.name)
            if render == .mix {
                result.files = 1
                result.lines.append("Mix · \(length) frames · \(clock.rate) Hz · master gain \(project.masterGainDB.formatted()) dB")
                if !master.isEmpty { result.lines.append("Master effects included · " + master.joined(separator: ", ")) }
            } else {
                result.lines.append("\(clock.rate) Hz · master gain and effects omitted")
            }
            for track in project.tracks {
                let live = audible.contains(track.id)
                let state = track.muted ? "muted" : !live ? "outside solo" : track.solo ? "solo" : "audible"
                let title = "\(track.name) (\(state))"
                if render == .mix && !live {
                    result.lines.append("\(title) · omitted from mix")
                    continue
                }
                if render == .tracks && track.duration == 0 || render == .clips && track.regions.isEmpty {
                    result.lines.append("\(title) · no audio file")
                    continue
                }
                if !live { result.containsPrivateAudio = true }
                let inserts = track.inserts.filter { !$0.bypassed }.map(\.descriptor.name)
                let status = render == .clips ? "omitted" : "included"
                var line = title
                if render == .tracks {
                    result.files += 1
                    line += " · Audio-\(result.files).wav · \(try clock.frame(track.duration)) frames"
                }
                if render == .mix { line += " · included in mix" }
                if !live { line += " · included despite \(state) state" }
                result.lines.append(line)
                if !inserts.isEmpty { result.lines.append("Effects \(status) · " + inserts.joined(separator: ", ")) }
                if track.automation != nil || track.gainDB != 0 || track.pan != 0 {
                    result.lines.append("Gain, pan and automation \(status)")
                }
                for region in track.regions.sorted(by: { $0.start < $1.start }) {
                    guard let audio = project.assets[region.asset] else { throw AudioEditError.unreadableAudio }
                    let duration = try clock.length(region.start..<region.end)
                    guard duration > 0 else { throw TimelineFailure.invalid("“\(region.name)” is shorter than one frame at this rate.") }
                    var detail = "\(region.name) · start \(try clock.frame(region.start)) · \(duration) frames"
                    if render == .clips {
                        let range = sourceRange(region.source, frames: audio.frameCount, handles: handles)
                        let offset = try clock.frame(region.source.lowerBound - range.lowerBound)
                        let file: (index: Int, frames: Int)
                        if handles == nil, let existing = files[region.asset] { file = existing }
                        else {
                            result.files += 1
                            file = (result.files, max(try clock.frame(range.count), offset + duration))
                            files[region.asset] = file
                        }
                        let before = min(offset, file.frames - duration)
                        let after = file.frames - duration - before
                        if before > 0 || after > 0 { result.containsPrivateAudio = true }
                        detail += " · Audio-\(file.index).wav · \(file.frames) frames in file"
                        detail += " · \(before) before, \(after) after"
                    }
                    if audio.rack != nil { detail += " · rack audio included, settings omitted" }
                    result.lines.append(detail)
                }
            }
            if omitted > 0 { result.lines.append("\(omitted) sources outside the arrangement omitted.") }
            if !project.folders.isEmpty { result.lines.append("Track folders omitted.") }
            if !project.namedRanges.isEmpty { result.lines.append("Named ranges omitted.") }
            if result.files == 0 { result.issue = "There is no audio to transfer." }
        } catch { result.issue = error.localizedDescription }
        return result
    }
}
