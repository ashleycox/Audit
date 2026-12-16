import Foundation

enum DeliveryVerification {
    struct Source: Sendable {
        let frames: Range<Int>
        let rate: Double
        let track: UUID?

        init(plan: ExportPlan, item: ExportSource.Item, renderedFrames: Int) {
            let start = item.range?.lowerBound ?? 0
            let limit = item.range?.upperBound ?? plan.source.duration
            frames = start..<(start + min(limit - start, renderedFrames))
            rate = plan.source.rate
            track = item.track
        }

        // Output frames can be at a different sample rate. Translate them into document frames
        // before offering to locate a finding in the source.
        func frame(for outputFrame: Int, at outputRate: Double) -> Int? {
            guard outputFrame >= 0, outputRate > 0,
                  let relative = Int(exactly: (Double(outputFrame) * rate / outputRate).rounded(.down)),
                  relative < frames.count else { return nil }
            return frames.lowerBound + relative
        }
    }

    struct Expectation: Sendable {
        let format: AudioFiles.WrittenFormat
        let encoding: AudioEncoding
        let source: Source
        let includesMarkers: Bool

        var rate: Double { encoding == .opus ? 48_000 : format.sampleRate }
        var frames: Int {
            if rate == format.sampleRate { return format.frames }
            return Int(exactly: (Double(format.frames) * rate / format.sampleRate).rounded()) ?? Int.max
        }

        var frameTolerance: Int { encoding == .opus && rate != format.sampleRate ? 1 : 0 }
    }

    struct Reading: Sendable {
        let rate: Double
        let channels: Int
        let frames: Int
        let loudness: Double?
        let truePeak: TruePeakAnalysis.Peak?
        let peakChannel: Int?
        let markerCount: Int?
    }

    struct Finding: Sendable {
        let message: String
        var frame: Int? = nil
        var correction: ExportCorrection = .location
    }

    struct Report: Identifiable, Sendable {
        let url: URL
        let accessURL: URL
        let expectation: Expectation
        let reading: Reading?
        let findings: [Finding]

        var id: URL { url }
        var displayPath: String {
            let root = accessURL.pathComponents
            let path = url.pathComponents
            guard path.count > root.count, path.starts(with: root) else { return url.lastPathComponent }
            return path.dropFirst(root.count).joined(separator: "/")
        }
        var status: String {
            if reading == nil { return "Unable to verify" }
            if !findings.isEmpty { return "Needs review" }
            if expectation.format.channels > 2, expectation.format.speakers == nil {
                return "Format and duration checked. Speaker positions unspecified."
            }
            return "Verified"
        }
        var flaggedFrame: Int? { findings.lazy.compactMap(\.frame).first }
        var sourceFrame: Int? {
            guard let reading, let flaggedFrame, reading.rate == expectation.rate,
                  abs(reading.frames - expectation.frames) <= expectation.frameTolerance else { return nil }
            return expectation.source.frame(for: flaggedFrame, at: reading.rate)
        }

        @concurrent func flaggedAudio() async throws -> AudioClip {
            guard let frame = flaggedFrame else { throw AudioEditError.invalidRange }
            let access = accessURL.startAccessingSecurityScopedResource()
            defer { if access { accessURL.stopAccessingSecurityScopedResource() } }
            let clip = try DeliveryVerification.read(url, matching: expectation.format.identity)
            guard (0..<clip.frameCount).contains(frame) else { throw AudioEditError.invalidRange }
            let half = Int(exactly: (clip.sampleRate * 2).rounded(.down)) ?? 0
            let start = frame - min(frame, half)
            let finish = frame + min(clip.frameCount - frame, max(1, half))
            return clip.sliced(start..<finish)
        }
    }

    @concurrent static func inspect(_ url: URL, accessURL: URL, expectation: Expectation,
                                    specification: DeliverySpecification) async throws -> Report {
        let access = accessURL.startAccessingSecurityScopedResource()
        defer { if access { accessURL.stopAccessingSecurityScopedResource() } }
        do {
            try Task.checkCancellation()
            let clip = try read(url, matching: expectation.format.identity)
            let markers = try markers(in: clip, at: url, encoding: expectation.encoding)
            let peaks = clip.frameCount > 0 ? try TruePeakAnalysis.measure(clip, range: 0..<clip.frameCount) : []
            let peak = peaks.enumerated().max { $0.element.amplitude < $1.element.amplitude }
            var loudestWindow: (frame: Int, value: Double)?
            let loudness: Double?
            if (1...8).contains(clip.channelCount), (4_000...768_000).contains(clip.sampleRate), clip.frameCount > 0 {
                loudness = try LevelAnalysis.readings(clip, channels: Array(0..<clip.channelCount), loudness: true,
                                                      includeRange: false, individual: false) { window, value in
                    if let value, value > (loudestWindow?.value ?? -.infinity) {
                        loudestWindow = (window.lowerBound + window.count / 2, value)
                    }
                }.combined.level
            } else { loudness = nil }
            let reading = Reading(rate: clip.sampleRate, channels: clip.channelCount, frames: clip.frameCount,
                                  loudness: loudness, truePeak: peak?.element, peakChannel: peak.map { $0.offset + 1 },
                                  markerCount: markers?.count)
            var findings = formatFindings(clip, expectation: expectation, specification: specification)
            if let maximum = specification.maximumTruePeak {
                if let peak, let db = peak.element.decibels, db > maximum {
                    findings.append(.init(message: "Channel \(peak.offset + 1) exceeds the \(level(maximum)) dBTP limit. Lower the level or adjust limiting before exporting again.",
                                          frame: peak.element.frame, correction: .peak))
                } else if peak == nil {
                    findings.append(.init(message: "True peak could not be measured. Check that this export contains audio.", correction: .peak))
                }
            }
            if let target = specification.loudnessTarget {
                if let loudness, abs(loudness - target) > specification.loudnessTolerance {
                    let relation = loudness > target ? "above" : "below"
                    findings.append(.init(message: "Integrated loudness is \(relation) \(level(target)) LUFS by more than \(level(specification.loudnessTolerance)) LU. Check the mix level before exporting again.",
                                          frame: loudness > target ? (loudestWindow?.frame ?? peak?.element.frame) : nil, correction: .loudness))
                } else if loudness == nil {
                    findings.append(.init(message: "Integrated loudness could not be measured. Check the channel layout, the duration and whether the audio is above the loudness gate.", correction: .loudness))
                }
            }
            if let markers { findings += markerFindings(markers, reading: reading, expectation: expectation) }
            try Task.checkCancellation()
            try requireCurrent(url, matching: expectation.format.identity)
            return .init(url: url, accessURL: accessURL, expectation: expectation, reading: reading, findings: findings)
        } catch {
            try Task.checkCancellation()
            return .init(url: url, accessURL: accessURL, expectation: expectation, reading: nil,
                         findings: [.init(message: "AUdit could not verify this export. " + error.localizedDescription)])
        }
    }

    private static func read(_ url: URL, matching identity: AudioFiles.WrittenFileIdentity) throws -> AudioClip {
        try requireCurrent(url, matching: identity)
        let clip = try AudioFiles.read(url)
        try requireCurrent(url, matching: identity)
        return clip
    }

    // A measurement is meaningful only for the file that the verifier opened. Recheck the file
    // identity before attaching results to its URL.
    private static func requireCurrent(_ url: URL, matching identity: AudioFiles.WrittenFileIdentity) throws {
        guard let current = try? AudioFiles.WrittenFileIdentity(at: url) else {
            throw ToolFailure.problem("The exported file is missing or cannot be opened.")
        }
        guard current == identity else {
            throw ToolFailure.problem("The exported file changed. Export it again to verify the new file.")
        }
    }

    private static func formatFindings(_ clip: AudioClip, expectation: Expectation,
                                       specification: DeliverySpecification) -> [Finding] {
        var findings: [Finding] = []
        if clip.sampleRate != expectation.rate {
            findings.append(.init(message: "The export should decode at \(expectation.rate.formatted()) Hz. Check the encoder’s sample rate.", correction: .rate))
        }
        if let required = specification.sampleRate, Double(required) != clip.sampleRate, Double(required) != expectation.rate {
            findings.append(.init(message: "The delivery requires \(required.formatted()) Hz. Choose that rate in the encoder settings.", correction: .rate))
        }
        if clip.channelCount != expectation.format.channels {
            findings.append(.init(message: "The encoder received \(expectation.format.channels.formatted()) channels. Check the encoder’s channel setting.", correction: .channels))
        }
        if let speakers = expectation.format.speakers, speakers != StereoDownmix.labels(clip) {
            findings.append(.init(message: "The decoded speakers differ from the encoder input. Check the channel layout or export individual mono files.", correction: .channels))
        }
        if expectation.encoding == .wave {
            if expectation.format.broadcastReference != clip.sourceFormat?.broadcastReference {
                findings.append(.init(message: "The Broadcast WAV time reference changed. Check the source clock and exported range.", correction: .clock))
            }
            if expectation.format.xmlReference != clip.sourceFormat?.xmlReference {
                findings.append(.init(message: "The iXML timestamp changed. Check the timestamp and sample rate.", correction: .clock))
            }
        }
        if let required = specification.channels, required != clip.channelCount, required != expectation.format.channels {
            findings.append(.init(message: "The delivery requires \(required.formatted()) channels. Check the encoder’s channel setting.", correction: .channels))
        }
        if clip.sampleRate == expectation.rate, abs(clip.frameCount - expectation.frames) > expectation.frameTolerance {
            findings.append(.init(message: "The export should contain \(expectation.frames.formatted()) frames. Check the export range and any encoder padding.", correction: .range))
        }
        return findings
    }

    private static func markers(in clip: AudioClip, at url: URL, encoding: AudioEncoding) throws -> [AudioClip.Cue]? {
        switch encoding {
        case .wave, .aiff: return try ContainerMarkers.read(url).cues
        case .aac, .alac, .mp3:
            let tags = try EncodedFileMetadata.read(url, encoding: encoding)
            let chapters = try AudioChapters.read(tags, encoding: encoding)
            return AudioChapters.cues(chapters, encoding: encoding, rate: clip.sampleRate, frames: clip.frameCount)
        case .flac:
            guard let format = clip.sourceFormat else { return clip.cuePoints }
            let tags = format.containerTags
            let named = try tags[FLACDiscLayout.markerKey].map { data in
                try JSONDecoder().decode([FLACDiscLayout.Marker].self, from: data)
                    .map { AudioClip.Cue(frame: $0.frame, name: $0.name) }
            } ?? []
            let native = tags[FLACDiscLayout.nativeKey].flatMap(FLACDiscLayout.Native.init)?.cues(disc: format.discID) ?? []
            let text = tags[FLACDiscLayout.textKey].flatMap(FLACDiscLayout.TextSheet.init)?.cues(disc: format.discID, rate: clip.sampleRate) ?? []
            let all = named + native + text
            let unique = Dictionary(grouping: all, by: \.frame)
            return unique.keys.sorted().compactMap { unique[$0]?.first }
        default: return nil
        }
    }

    private static func markerFindings(_ markers: [AudioClip.Cue], reading: Reading,
                                       expectation: Expectation) -> [Finding] {
        var findings: [Finding] = []
        if let invalid = markers.first(where: { !(0...reading.frames).contains($0.frame) }) {
            findings.append(.init(message: "A marker at frame \(invalid.frame.formatted()) is outside the decoded audio. Check the source markers and export range.", correction: .markers))
        }
        if !expectation.includesMarkers, !markers.isEmpty {
            findings.append(.init(message: "This file contains markers even though the encoder settings omit them.", correction: .markers))
        } else {
            let names = Dictionary(grouping: markers, by: \.frame)
            let missing = expectation.format.cues.filter { cue in
                let expectedName: String
                if expectation.encoding == .aiff {
                    let bytes = (cue.name.data(using: .macOSRoman, allowLossyConversion: true) ?? Data()).prefix(255)
                    expectedName = String(data: bytes, encoding: .macOSRoman) ?? ""
                } else if expectation.encoding == .wave { expectedName = String(cue.name.prefix { $0 != "\0" }) }
                else { expectedName = cue.name }
                return names[cue.frame]?.contains(where: { $0.name == expectedName }) != true
            }
            if let first = missing.first {
                let frame = (0..<reading.frames).contains(first.frame) ? first.frame : nil
                let label = missing.count == 1 ? "One expected marker is missing or has changed." : "\(missing.count.formatted()) expected markers are missing or have changed."
                findings.append(.init(message: label + " Check the marker at frame \(first.frame.formatted()) and the encoder’s marker setting.", frame: frame, correction: .markers))
            }
            let expectedFrames = Set(expectation.format.cues.map(\.frame))
            if let first = markers.first(where: { (0...reading.frames).contains($0.frame) && !expectedFrames.contains($0.frame) }) {
                let frame = first.frame < reading.frames ? first.frame : nil
                findings.append(.init(message: "The export has an unexpected marker at frame \(first.frame.formatted()). Check the source markers.",
                                      frame: frame, correction: .markers))
            }
        }
        return findings
    }

    // Keep the raw measurements available for comparison. Format only the displayed reading so
    // rounding cannot affect pass or fail.
    static func level(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
}
