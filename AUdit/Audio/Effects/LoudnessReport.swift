import Foundation

struct LoudnessReport: Identifiable, Sendable, Codable {
    struct Window: Identifiable, Sendable, Codable {
        let range: Range<Int>
        let level: Double?
        var id: Int { range.lowerBound }
    }

    var id = UUID()
    let range: Range<Int>
    let rate: Double
    let integrated: Double?
    let loudnessRange: Double?
    let truePeaks: [TruePeakAnalysis.Peak]
    let windows: [Window]
    let loudestFirst: [Window]

    @concurrent static func measure(_ clip: AudioClip, range: Range<Int>) async throws -> Self {
        let peaks = try TruePeakAnalysis.measure(clip, range: range)
        let span = clip.sliced(range)
        var windows: [Window] = []
        let level: LevelAnalysis.Reading?
        if (1...8).contains(clip.channelCount), (4_000...768_000).contains(clip.sampleRate) {
            level = try LevelAnalysis.readings(span, channels: Array(0..<span.channelCount), loudness: true,
                                               includeRange: true, individual: false) { local, value in
                windows.append(Window(range: (local.lowerBound + range.lowerBound)..<(local.upperBound + range.lowerBound), level: value))
            }.combined
        } else { level = nil }
        // Keep chronological windows for export and retain a separate loudest-first ordering for
        // navigation, with frame order breaking ties.
        let loudestFirst = windows.sorted {
            let left = $0.level ?? -.infinity, right = $1.level ?? -.infinity
            return left == right ? $0.id < $1.id : left > right
        }
        return Self(range: range, rate: clip.sampleRate, integrated: level?.level, loudnessRange: level?.range,
                    truePeaks: peaks, windows: windows, loudestFirst: loudestFirst)
    }

    @concurrent func writeCSV(to url: URL, channel: Int?) async throws {
        let number = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.fractionLength(6))
        func cell(_ value: Double?) -> String { value.map { $0.formatted(number) } ?? "" }
        var csv = "measure,channel,start_frame,end_frame_exclusive,start_seconds,end_seconds,value,unit,sample_rate_hz\r\n"
        func add(_ measure: String, _ channel: Int? = nil, _ start: Int, _ finish: Int?, _ value: Double?, _ units: String) {
            let columns = [measure, channel.map(String.init) ?? "", String(start), finish.map(String.init) ?? "",
                           cell(Double(start) / rate), cell(finish.map { Double($0) / rate }), cell(value), units, cell(rate)]
            csv += columns.joined(separator: ",") + "\r\n"
        }
        add("Integrated loudness", channel.map { $0 + 1 }, range.lowerBound, range.upperBound, integrated, "LUFS")
        add("Loudness range", channel.map { $0 + 1 }, range.lowerBound, range.upperBound, loudnessRange, "LU")
        for (index, peak) in truePeaks.enumerated() {
            add("True peak", (channel ?? index) + 1, peak.frame, nil, peak.decibels, "dBTP")
        }
        for window in windows {
            try Task.checkCancellation()
            add("Short-term loudness", channel.map { $0 + 1 }, window.range.lowerBound, window.range.upperBound, window.level, "LUFS")
        }
        try Task.checkCancellation()
        try csv.write(to: url, atomically: true, encoding: .utf8)
    }
}
