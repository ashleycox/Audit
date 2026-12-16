import CoreMedia
import Foundation
import Synchronization

struct RecordingHistory: Codable, Sendable {
    struct Entry: Codable, Identifiable, Equatable, Sendable {
        enum Kind: String, CaseIterable, Codable, Sendable {
            case caption = "Caption", sound = "Sound", level = "Level", warning = "Warning", cue = "Cue"
            var title: String { self == .cue ? "Marker" : rawValue }
        }
        var id = UUID()
        var kind: Kind
        var range: Range<Int>
        var text: String
        var source: String
        var channelRange: Range<Int>
        var track: UUID?
    }
    var sampleRate: Double
    var entries: [Entry]
    var track: UUID?
    var language: String?
    var take: RecoverableTake?
    private enum CodingKeys: CodingKey { case sampleRate, entries, track, language }

    /// Filter the disk representation without mutating the live session.
    /// Warning and cue positions remain in the original take's clock.
    func retained(analysis: Bool) -> Self {
        guard !analysis else { return self }
        var result = self
        result.entries.removeAll { $0.kind == .caption || $0.kind == .sound }
        result.language = nil
        return result
    }

    func landmarks(at origin: Int, advance: Int, in destination: Range<Int>, rate: Double, sourceTrack: UUID? = nil) -> [AudioLandmark] {
        guard rate.isFinite, rate > 0, sampleRate.isFinite, sampleRate > 0 else { return [] }
        // Apply the same input timing correction used to place the take. The saved rows use take
        // frames and need conversion before they can navigate the destination timeline.
        let (offset, overflow) = origin.subtractingReportingOverflow(advance)
        guard !overflow else { return [] }
        func position(_ frame: Int) -> Int? {
            guard let scaled = Int(exactly: (Double(frame) * rate / sampleRate).rounded()) else { return nil }
            let (position, overflow) = scaled.addingReportingOverflow(offset)
            return overflow ? nil : position
        }
        return entries.compactMap { row in
            guard row.kind == .caption || row.kind == .sound, let first = position(row.range.lowerBound), let last = position(row.range.upperBound), first < last else { return nil }
            let range = (first..<last).clamped(to: destination)
            guard !range.isEmpty else { return nil }
            return AudioLandmark(id: row.id, kind: row.kind == .caption ? .transcript : .sound, range: range,
                                 text: row.text, sourceLabel: row.source, sourceTrack: sourceTrack, sourceLanguage: language)
        }
    }

    static func location(in folder: URL) -> URL { folder.appending(path: "Recording History.json") }
    @concurrent static func read(_ take: RecoverableTake) async throws -> Self {
        if let rows = take.recentEvents, let rate = take.recentRate { return Self(sampleRate: rate, entries: rows) }
        let history = try JSONDecoder().decode(Self.self, from: Data(contentsOf: location(in: take.id)))
        guard history.sampleRate.isFinite, history.sampleRate > 0,
              history.entries.allSatisfy({ $0.range.lowerBound >= 0 && !$0.channelRange.isEmpty && $0.channelRange.lowerBound >= 0 }) else { throw AudioEditError.invalidFormat }
        return history
    }
}

/// All writes originate on analysis or capture-control queues, never on the HAL callback.
final class RecordingHistoryLog: Sendable {
    private struct State {
        var entries: [RecordingHistory.Entry] = []
        var pending: RecordingHistory.Entry?
        var lastSound: Int?
        var lastMeterFrame: Int?
        var lastPoll = 0
        var peaks: [UUID: (source: String, channels: Range<Int>, level: Float)] = [:]
    }
    private let state = Mutex(State())
    let source: String
    let channels: Range<Int>
    let rate: Double
    init(source: String, channels: Range<Int>, rate: Double) {
        self.source = source
        self.channels = channels
        self.rate = rate
    }

    private func bounds(_ time: CMTimeRange) -> Range<Int>? {
        guard time.isValid, time.start.isNumeric, time.end.isNumeric,
              let first = Int(exactly: (time.start.seconds * rate).rounded()), let end = Int(exactly: (time.end.seconds * rate).rounded()),
              end > max(0, first) else { return nil }
        return max(0, first)..<end
    }

    func caption(_ text: String, time: CMTimeRange, final: Bool) {
        guard let range = bounds(time) else { return }
        let row = RecordingHistory.Entry(kind: .caption, range: range, text: text, source: source, channelRange: channels)
        state.withLock { value in
            if final { value.entries.append(row); value.pending = nil }
            else { value.pending = row }
        }
    }

    func sound(_ label: String?, time: CMTimeRange) {
        guard let range = bounds(time) else { return }
        state.withLock { value in
            guard let label else { value.lastSound = nil; return }
            if let index = value.lastSound, value.entries[index].text == label, range.lowerBound <= value.entries[index].range.upperBound {
                let previous = value.entries[index].range
                value.entries[index].range = previous.lowerBound..<max(range.upperBound, previous.upperBound)
            } else {
                value.lastSound = value.entries.count
                value.entries.append(.init(kind: .sound, range: range, text: label, source: source, channelRange: channels))
            }
        }
    }

    func record(frame: Int, levels: [(UUID, String, Range<Int>, Float)]) {
        guard frame > 0 else { return }
        state.withLock { value in
            guard frame > value.lastPoll else { return }
            value.lastPoll = frame
            for (track, source, range, peak) in levels {
                value.peaks[track] = (source, range, max(peak, value.peaks[track]?.level ?? 0))
            }
            guard value.lastMeterFrame.map({ frame - $0 >= max(1, Int(rate)) }) ?? true else { return }
            for (source, range, level) in value.peaks.values {
                value.entries.append(.init(kind: .level, range: (frame - 1)..<frame,
                                           text: "Peak " + ChannelLevels.label(level) + " dBFS", source: source, channelRange: range))
            }
            value.peaks.removeAll(keepingCapacity: true)
            value.lastMeterFrame = frame
        }
    }

    func failure(_ text: String) {
        state.withLock { value in
            let frame = max(0, (value.lastMeterFrame ?? 1) - 1)
            value.entries.append(.init(kind: .warning, range: frame..<(frame + 1), text: text, source: source, channelRange: channels))
        }
    }

    func warning(_ row: RecordingHistory.Entry) {
        state.withLock { $0.entries.append(row) }
    }

    func cue(_ text: String, at frame: Int) {
        guard frame >= 0, frame < Int.max else { return }
        state.withLock { $0.entries.append(.init(kind: .cue, range: frame..<(frame + 1), text: text, source: source, channelRange: channels)) }
    }

    func snapshot(frames: Int) -> RecordingHistory {
        let entries = state.withLock { state -> [RecordingHistory.Entry] in
            var entries = state.entries
            if state.lastPoll > 0 {
                for (source, range, level) in state.peaks.values {
                    let frame = state.lastPoll
                    entries.append(.init(kind: .level, range: (frame - 1)..<frame, text: "Peak " + ChannelLevels.label(level) + " dBFS",
                                         source: source, channelRange: range))
                }
            }
            if var pending = state.pending { pending.text = "Draft · " + pending.text; entries.append(pending) }
            return entries
        }
        // Only keep event ranges that meet the saved take. Recognition and meter events can finish
        // near the final frame and need to be clipped to the available audio.
        let limit = 0..<max(0, frames)
        return RecordingHistory(sampleRate: rate, entries: entries.compactMap { entry in
            var row = entry
            row.range = entry.range.clamped(to: limit)
            return row.range.isEmpty ? nil : row
        }.sorted { $0.range.lowerBound < $1.range.lowerBound })
    }
}
