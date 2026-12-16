import Foundation

/// Reusable summaries contain no audio or references to mapped media. Positions in a tile
/// are local so an edit can move the original samples without invalidating their summaries.
actor WaveformPeakCache {
    static let shared = WaveformPeakCache(byteLimit: budget(in: .standard))
    static func budget(in defaults: UserDefaults) -> Int {
        let value = defaults.object(forKey: "waveformCacheMiB") as? Int ?? 32
        return min(1024, max(0, value)) * 1_048_576
    }
    private static let cellFrames = 128

    /// Clip gain, source-frame fades and channel routing determine the dry sound of a timeline region.
    /// Its name, timeline position, track volume and plug-ins have no effect on these bins.
    struct Projection: Hashable, Sendable {
        let fadeIn: Range<Int>?
        let fadeOut: Range<Int>?
        let mono: Bool
        let layout: Data?
        let gainDB: Double
        var fadeInShape: ClipFadeShape?
        var fadeOutShape: ClipFadeShape?
        var channelCount: Int { mono ? 1 : 2 }
    }

    private struct TileKey: Hashable {
        let store: UUID
        let source: Range<Int>
        let projection: Projection?
        let sourceShift: Int
        let activityDB: Int
    }

    private struct Request: Hashable {
        let clip: UUID
        let projection: Projection?
        let range: Range<Int>
        let width: Int
        let activityDB: Int
    }

    private struct Summary {
        var bin = WaveformPeaks.Bin()
        var signal = WaveformPeaks.Signal()

        mutating func measure(_ sample: Double, frame: Int, threshold: Double) {
            guard sample.isFinite else { signal.hasNonfiniteSamples = true; return }
            signal.measure(sample, at: frame, threshold: threshold)
            let value = max(-Float.greatestFiniteMagnitude, min(Float.greatestFiniteMagnitude, Float(sample)))
            bin.low = min(bin.low, value)
            bin.high = max(bin.high, value)
        }
    }

    // Coarse entries have a separate budget so close zooms cannot evict a long file's overview.
    private var coarse: BoundedWaveformCache<TileKey, [Summary]>
    private var fine: BoundedWaveformCache<TileKey, [Summary]>
    private var completed: BoundedWaveformCache<Request, WaveformPeaks>
    private(set) var builtTiles = 0
    private var since = Date.now

    var usage: (bytes: Int, limit: Int, since: Date) {
        (coarse.used + fine.used + completed.used, coarse.limit + fine.limit + completed.limit, since)
    }

    /// Releasing summaries never releases any audio. Replace all three
    /// queues under the cache actor so a smaller budget applies immediately.
    func clear(limit: Int? = nil) {
        let quarter = max(0, (limit ?? usage.limit) / 4)
        coarse = .init(limit: quarter)
        fine = .init(limit: quarter * 2)
        completed = .init(limit: quarter)
        since = .now
    }

    init(byteLimit: Int = 32 * 1024 * 1024) {
        let quarter = max(0, byteLimit / 4)
        coarse = .init(limit: quarter)
        fine = .init(limit: quarter * 2)
        completed = .init(limit: quarter)
    }

    func peaks(clip: AudioClip, range requested: Range<Int>, width: Int, activityDB: Int = -60,
               projection: Projection? = nil, projectedSamples: (@Sendable (Range<Int>) throws -> [Double])? = nil) async throws -> WaveformPeaks {
        try Task.checkCancellation()
        let range = requested.clamped(to: 0..<clip.frameCount)
        let count = min(max(1, width), range.count)
        guard count > 0 else { return .empty }
        let db = min(0, max(-150, activityDB))
        // A complete result belongs to the clip, channel projection and drawable frame
        // range. Underneath it, tiles can be reused even when an edit moves their source
        // samples.
        let request = Request(clip: clip.sampleIdentity, projection: projection, range: range, width: count, activityDB: db)
        if let ready = completed[request] { return ready }
        let threshold = pow(10, Double(db) / 20)
        let channels = projection?.channelCount ?? clip.channelCount
        let read: (Range<Int>) throws -> [Double] = projectedSamples ?? clip.interleaved
        var result = WaveformPeaks(channels: Array(repeating: Array(repeating: .init(), count: count), count: channels),
                                   signals: Array(repeating: .init(), count: channels))
        var spans = [(Range<Int>, UUID, Int)]()
        clip.forEachStoredSpan(in: range) { spans.append(($0, $1, $2)) }
        let tileFrames = max(Self.cellFrames, 16_384 / channels / Self.cellFrames * Self.cellFrames)
        var visited = 0
        for (visible, store, offset) in spans {
            var start = visible.lowerBound
            while start < visible.upperBound {
                try Task.checkCancellation()
                let source = offset + (start - visible.lowerBound)
                let length = min(tileFrames - source % tileFrames, visible.upperBound - start)
                let key = TileKey(store: store, source: source..<(source + length), projection: projection,
                                  sourceShift: projection == nil ? 0 : offset - visible.lowerBound, activityDB: db)
                try drawTile(read: read, channels: channels, start: start, length: length, key: key, request: request,
                         threshold: threshold, into: &result)
                start += length
                visited += 1
                // Yield between batches of tiles. Another task can populate the same request
                // while the actor is suspended, so check for that result before continuing.
                if visited.isMultiple(of: 8) {
                    await Task.yield()
                    if let ready = completed[request] { try Task.checkCancellation(); return ready }
                }
            }
        }
        try Task.checkCancellation()
        completed.insert(result, for: request, bytes: channels * (count * MemoryLayout<WaveformPeaks.Bin>.stride + MemoryLayout<WaveformPeaks.Signal>.stride + 32))
        return result
    }

    private func drawTile(read: (Range<Int>) throws -> [Double], channels: Int, start: Int, length: Int, key: TileKey, request: Request,
                          threshold: Double, into result: inout WaveformPeaks) throws {
        let scale = Double(request.width) / Double(request.range.count)
        func column(_ offset: Int) -> Int {
            min(request.width - 1, Int(Double((start - request.range.lowerBound) + offset) * scale))
        }
        func merge(_ summaries: [Summary], index: Int, column: Int) {
            for channel in 0..<channels {
                let summary = summaries[index + channel]
                result.channels[channel][column].low = min(result.channels[channel][column].low, summary.bin.low)
                result.channels[channel][column].high = max(result.channels[channel][column].high, summary.bin.high)
                result.signals[channel].merge(summary.signal, frameOffset: start)
            }
        }
        func drawSamples(_ values: [Double], frames: Range<Int>, bufferStart: Int) {
            for frame in frames {
                let bin = column(frame)
                for channel in 0..<channels {
                    let value = values[(frame - bufferStart) * channels + channel]
                    guard value.isFinite else { result.signals[channel].hasNonfiniteSamples = true; continue }
                    result.signals[channel].measure(value, at: start + frame, threshold: threshold)
                    let sample = max(-Float.greatestFiniteMagnitude, min(Float.greatestFiniteMagnitude, Float(value)))
                    result.channels[channel][bin].low = min(result.channels[channel][bin].low, sample)
                    result.channels[channel][bin].high = max(result.channels[channel][bin].high, sample)
                }
            }
        }
        let first = column(0), last = column(length - 1)
        if first == last, let hit = coarse[key] {
            merge(hit, index: 0, column: first)
            return
        }

        // At sample zoom, use a single contiguous read. Caching one summary per sample would
        // use more space than the samples themselves and would not accelerate the drawing.
        let cellFrames = Self.cellFrames
        let useCells = request.range.count / request.width >= cellFrames && length >= cellFrames
        if !useCells {
            let raw = try read(start..<(start + length))
            drawSamples(raw, frames: 0..<length, bufferStart: 0)
            return
        }

        let cells: [Summary]
        var raw: [Double]?
        if let hit = fine[key] { cells = hit }
        else {
            let values = try read(start..<(start + length))
            raw = values
            var measured = Array(repeating: Summary(), count: ((length + cellFrames - 1) / cellFrames) * channels)
            for frame in 0..<length {
                let index = frame / cellFrames * channels
                for channel in 0..<channels {
                    measured[index + channel].measure(values[frame * channels + channel], frame: frame, threshold: threshold)
                }
            }
            var whole = Array(repeating: Summary(), count: channels)
            for index in measured.indices {
                let channel = index % channels
                whole[channel].bin.low = min(whole[channel].bin.low, measured[index].bin.low)
                whole[channel].bin.high = max(whole[channel].bin.high, measured[index].bin.high)
                whole[channel].signal.merge(measured[index].signal, frameOffset: 0)
            }
            builtTiles += 1
            coarse.insert(whole, for: key, bytes: whole.count * MemoryLayout<Summary>.stride)
            fine.insert(measured, for: key, bytes: measured.count * MemoryLayout<Summary>.stride)
            if first == last {
                merge(whole, index: 0, column: first)
                return
            }
            cells = measured
        }

        for base in stride(from: 0, to: length, by: cellFrames) {
            let end = min(base + cellFrames, length)
            let first = column(base)
            if first == column(end - 1) {
                merge(cells, index: base / cellFrames * channels, column: first)
            } else {
                // A pixel edge splits this cell. Read only that boundary when the tile is cached.
                if let raw {
                    drawSamples(raw, frames: base..<end, bufferStart: 0)
                } else {
                    let edge = try read((start + base)..<(start + end))
                    drawSamples(edge, frames: base..<end, bufferStart: base)
                }
            }
        }
    }
}

/// A FIFO with a byte budget and amortized constant-time eviction. The allowance includes
/// the dictionary and queue bookkeeping in addition to the contiguous summary payload.
private struct BoundedWaveformCache<Key: Hashable, Value> {
    let limit: Int
    private(set) var used = 0
    private var values = [Key: (Value, Int)]()
    private var order = [Key]()
    private var head = 0

    init(limit: Int) { self.limit = limit }
    subscript(_ key: Key) -> Value? { values[key]?.0 }

    mutating func insert(_ value: Value, for key: Key, bytes: Int) {
        let cost = bytes + 256
        // Skip entries larger than the entire budget and avoid duplicate queue entries. The
        // FIFO can then evict each cached value at most once.
        guard cost <= limit, values[key] == nil else { return }
        while used > limit - cost {
            if let evicted = values.removeValue(forKey: order[head]) { used -= evicted.1 }
            head += 1
        }
        if head >= 256 && head >= order.count / 2 {
            order.removeFirst(head)
            head = 0
        }
        order.append(key)
        values[key] = (value, cost)
        used += cost
    }
}
