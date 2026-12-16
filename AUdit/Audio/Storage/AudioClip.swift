import Foundation

enum AudioEditError: LocalizedError {
    case invalidFormat, invalidRange, incompatibleFormat, unsupportedEncoding(String), invalidParameter, unreadableAudio

    var errorDescription: String? {
        switch self {
        case .invalidFormat: "The audio has an invalid sample rate, channel count, or frame count."
        case .invalidRange: "The selection extends beyond the audio."
        case .incompatibleFormat: "The audio must have the same sample rate and channel count."
        case .unsupportedEncoding(let name): "This audio encoding is unavailable: " + name
        case .invalidParameter: "An audio parameter is outside its supported range."
        case .unreadableAudio: "The audio could not be decoded completely."
        }
    }
}

/// Immutable pieces reference source PCM or processed Float64 samples. Integer PCM up to
/// 32 bits is exactly representable. Slices and edit history share the underlying pages.
struct AudioClip: Sendable {
    struct Cue: Codable, Sendable, Equatable {
        var frame: Int
        var name: String
        var discIndex: FLACDiscIndex?

        func moved(to position: Int) -> Self {
            var cue = self
            cue.frame = position
            return cue
        }
    }

    var rack: RackSnapshot?
    private var orderedCues: [Cue] = []
    var namedRanges: [TimelineNamedRange] = []
    /// At a shared frame, keep the first named cue, or an unnamed cue if neither has a name.
    var cuePoints: [Cue] {
        get { orderedCues }
        set {
            let last = frameCount
            var previous = -1
            if newValue.allSatisfy({ cue in
                defer { previous = cue.frame }
                return cue.frame > previous && cue.frame <= last
            }) {
                orderedCues = newValue
            } else {
                var unique = [Int: Cue]()
                for cue in newValue where (0...last).contains(cue.frame) {
                    if unique[cue.frame] == nil || unique[cue.frame]?.name.isEmpty == true {
                        unique[cue.frame] = cue
                    }
                }
                orderedCues = unique.values.sorted { $0.frame < $1.frame }
            }
        }
    }
    var cueFrames: [Int] {
        get { cuePoints.map(\.frame) }
        set {
            let existing = Dictionary(cuePoints.map { ($0.frame, $0) }, uniquingKeysWith: { first, _ in first })
            cuePoints = Set(newValue).filter { (0...frameCount).contains($0) }.sorted().map {
                existing[$0] ?? Cue(frame: $0, name: "")
            }
        }
    }

    struct SourceFormat: Codable, Sendable, Equatable {
        var fileExtension: String
        var formatID: UInt32
        var bits: Int
        var floatingPoint: Bool
        var metadata: [String: String]
        var channelLayout: Data?
        var containerTags: [String: Data] = [:]
        var fileInformation: EmbeddedSoundInfo?
        var xmlReference: UInt64?
        var clockOverflow: Bool?
        var discID = UUID()
    }

    private struct Piece: Sendable {
        let data: AudioSampleStore?  // A missing store represents digital silence of any duration.
        let offset: Int
        let end: Int     // Exclusive end in this clip, for binary search.
    }

    // Value copies for tags, cues and undo retain this identity. Sample edits construct a new clip.
    let sampleIdentity: UUID
    let sampleRate: Double
    let channelCount: Int
    private var pieces: [Piece]
    var sourceFormat: SourceFormat?
    var frameCount: Int { pieces.last?.end ?? 0 }

    /// A single unprojected span can retain its exact original sample bytes when archived.
    var packedSamples: (packing: PackedPCM, bytes: Data)? {
        guard pieces.count == 1, let piece = pieces.first else { return nil }
        return piece.data?.packedSamples(in: piece.offset..<(piece.offset + piece.end), channelCount: channelCount)
    }

    static let empty = AudioClip(sampleRate: 44_100, channelCount: 1, pieces: [])

    private init(sampleRate: Double, channelCount: Int, pieces: [Piece], sourceFormat: SourceFormat? = nil) {
        self.sampleIdentity = UUID()
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.pieces = pieces
        self.sourceFormat = sourceFormat
    }

    init(samples: [[Float]], sampleRate: Double) throws {
        guard let first = samples.first, samples.allSatisfy({ $0.count == first.count }) else {
            throw AudioEditError.invalidFormat
        }
        try Self.validate(frames: first.count, rate: sampleRate, channels: samples.count)
        var values = [Double]()
        values.reserveCapacity(first.count * samples.count)
        for frame in first.indices {
            for channel in samples { values.append(Double(channel[frame])) }
        }
        let data = values.withUnsafeBytes { Data($0) }
        self = try Self(stored: data, frames: first.count, rate: sampleRate, channels: samples.count)
    }

    init(stored data: Data?, frames: Int, rate: Double, channels: Int) throws {
        try Self.validate(frames: frames, rate: rate, channels: channels)
        if let data, data.count != frames * channels * MemoryLayout<Double>.stride { throw AudioEditError.invalidFormat }
        self.init(store: data.map { AudioSampleStore($0) }, frames: frames, rate: rate, channels: channels)
    }

    init(store: AudioSampleStore?, frames: Int, rate: Double, channels: Int) {
        self.init(sampleRate: rate, channelCount: channels, pieces: frames == 0 ? [] : [Piece(data: store, offset: 0, end: frames)])
    }

    static func silence(frames: Int, sampleRate: Double, channels: Int) throws -> Self {
        try Self(stored: nil, frames: frames, rate: sampleRate, channels: channels)
    }

    static func validate(frames: Int, rate: Double, channels: Int) throws {
        guard rate.isFinite, rate > 0, rate <= Double(UInt32.max), channels > 0, channels <= Int(UInt32.max),
              frames >= 0, frames <= Int.max / MemoryLayout<Double>.stride / channels else {
            throw AudioEditError.invalidFormat
        }
    }

    func sliced(_ range: Range<Int>) -> Self {
        var result = Self(sampleRate: sampleRate, channelCount: channelCount, pieces: [], sourceFormat: sourceFormat)
        visit(range) { piece, start, count in
            result.pieces.append(Piece(data: piece.data, offset: start, end: result.frameCount + count))
        }
        let bounded = range.clamped(to: 0..<frameCount)
        if bounded != 0..<frameCount {
            result.sourceFormat?.advanceClock(by: bounded.lowerBound, from: sampleRate, to: sampleRate)
        }
        result.cuePoints = cuePoints.compactMap { cue in
            guard bounded.contains(cue.frame) || (cue.frame == frameCount && bounded.upperBound == frameCount) else { return nil }
            return cue.moved(to: cue.frame - bounded.lowerBound)
        }
        result.namedRanges = namedRanges.compactMap { $0.sliced(to: bounded) }
        result.rack = rack?.sliced(bounded)
        return result
    }

    /// Each span keeps its source-frame offset. Repeated spans of one recording
    /// share the same channel view, including its waveform cache identity.
    func selectingChannels(_ indices: [Int]) throws -> Self {
        try validateChannels(indices)
        // Preserve the existing sample identity for an unchanged channel order. A subset or
        // permutation needs separate views of the original stores.
        if indices.elementsEqual(0..<channelCount) { return self }
        var views = [UUID: AudioSampleStore]()
        var result = Self(sampleRate: sampleRate, channelCount: indices.count, pieces: [], sourceFormat: sourceFormat)
        result.pieces.reserveCapacity(pieces.count)
        for piece in pieces {
            try Task.checkCancellation()
            let view = piece.data.map { source in
                if let existing = views[source.id] { return existing }
                let projected = AudioSampleStore(selecting: indices, from: source, channelCount: channelCount)
                views[source.id] = projected
                return projected
            }
            result.pieces.append(Piece(data: view, offset: piece.offset, end: piece.end))
        }
        result.orderedCues = orderedCues
        result.namedRanges = namedRanges
        result.sourceFormat?.invalidateProgrammeLevels()
        if let layout = StereoDownmix.labels(self) {
            result.sourceFormat?.channelLayout = StereoDownmix.layout(indices.map { layout[$0] })
        } else if sourceFormat?.channelLayout != nil {
            // A subset of discrete microphones is still discrete.
            result.sourceFormat?.channelLayout = OggCodec.Mapping.discreteLayout(channels: indices.count)
        }
        return result
    }

    func replacing(_ range: Range<Int>, with other: Self, includingEndCue: Bool = false) throws -> Self {
        guard range.lowerBound >= 0, range.upperBound <= frameCount else { throw AudioEditError.invalidRange }
        guard other.frameCount == 0 || (other.sampleRate == sampleRate && other.channelCount == channelCount) else {
            throw AudioEditError.incompatibleFormat
        }
        let remaining = frameCount - range.count
        guard other.frameCount <= Int.max / MemoryLayout<Double>.stride / channelCount - remaining else {
            throw AudioEditError.invalidFormat
        }
        var result = sliced(0..<range.lowerBound)
        // Only a deletion starting at zero exposes a later source sample at
        // the origin. Replacing a prefix with rendered audio preserves time.
        let removedPrefix = range.lowerBound == 0 && other.frameCount == 0 ? range.count : 0
        result.sourceFormat?.advanceClock(by: removedPrefix, from: sampleRate, to: sampleRate)
        func append(_ source: Self, range: Range<Int>) {
            source.visit(range) { piece, offset, count in
                result.pieces.append(Piece(data: piece.data, offset: offset, end: result.frameCount + count))
            }
        }
        append(other, range: 0..<other.frameCount)
        append(self, range: range.upperBound..<frameCount)
        // The suffix retains its original media but moves by the net length change. Translate the
        // cues separately so their document-frame offsets remain correct.
        let shift = other.frameCount - range.count
        let prefix = cuePoints.filter { $0.frame < range.lowerBound }
        let inserted = other.cuePoints.map { $0.moved(to: range.lowerBound + $0.frame) }
        // An effect whose input includes the end-of-file cue owns its new position.
        // An insertion leaves the destination end cue attached to the following audio.
        let suffix = includingEndCue && range.upperBound == frameCount ? [] :
            cuePoints.filter { $0.frame >= range.upperBound }.map { $0.moved(to: $0.frame + shift) }
        result.cuePoints = prefix + suffix + inserted
        result.namedRanges = namedRanges.compactMap { $0.replacing(range, withFrameCount: other.frameCount) }
        result.rack = try rack?.replacing(range, with: other)
        return result
    }

    func samples(channel: Int, in range: Range<Int>) -> [Float] {
        guard (0..<channelCount).contains(channel) else { return [] }
        let bounded = range.clamped(to: 0..<frameCount)
        var output = [Float](repeating: 0, count: bounded.count)
        output.withUnsafeMutableBufferPointer { buffer in
            if let destination = buffer.baseAddress { copySamples(channel: channel, in: bounded, to: destination) }
        }
        return output
    }

    /// The caller supplies space for every frame in the validated range.
    func copySamples(channel: Int, in range: Range<Int>, to destination: UnsafeMutablePointer<Float>) {
        precondition((0..<channelCount).contains(channel) && range.lowerBound >= 0 && range.upperBound <= frameCount)
        var output = destination
        visit(range) { piece, start, count in
            if let store = piece.data {
                store.copySamples(channel: channel, in: start..<(start + count), channelCount: channelCount, to: output)
            } else {
                output.update(repeating: 0, count: count)
            }
            output += count
        }
    }

    func interleaved(_ range: Range<Int>) -> [Double] {
        let bounded = range.clamped(to: 0..<frameCount)
        var output = [Double](repeating: 0, count: bounded.count * channelCount)
        output.withUnsafeMutableBufferPointer { buffer in
            if let base = buffer.baseAddress { copyInterleaved(bounded, to: base) }
        }
        return output
    }

    func copyInterleaved(_ range: Range<Int>, to destination: UnsafeMutablePointer<Double>) {
        precondition(range.lowerBound >= 0 && range.upperBound <= frameCount)
        var output = destination
        visit(range) { piece, start, count in
            let samples = count * channelCount
            if let store = piece.data {
                store.copyInterleaved(start..<(start + count), channelCount: channelCount, to: output)
            } else {
                output.update(repeating: 0, count: samples)
            }
            output += samples
        }
    }

    /// Omit virtual silence while retaining the immutable source coordinates for cached analysis.
    func forEachStoredSpan(in requested: Range<Int>, _ body: (Range<Int>, UUID, Int) throws -> Void) rethrows {
        var cursor = requested.clamped(to: 0..<frameCount).lowerBound
        try visit(requested) { piece, start, count in
            let end = cursor + count
            if let store = piece.data { try body(cursor..<end, store.id, start) }
            cursor = end
        }
    }

    func forEachStoredRange(in range: Range<Int>, _ body: (Range<Int>) throws -> Void) rethrows {
        try forEachStoredSpan(in: range) { span, _, _ in try body(span) }
    }

    private func visit(_ requested: Range<Int>, _ body: (Piece, Int, Int) throws -> Void) rethrows {
        let range = requested.clamped(to: 0..<frameCount)
        guard !range.isEmpty else { return }
        var low = 0
        // Piece endpoints are exclusive. Binary search finds the first span whose end lies after
        // the requested lower bound, then the visitor can walk forward.
        var high = pieces.count
        while low < high {
            let middle = low + (high - low) / 2
            if pieces[middle].end <= range.lowerBound { low = middle + 1 } else { high = middle }
        }
        var position = range.lowerBound
        while position < range.upperBound {
            let piece = pieces[low]
            let beginning = low == 0 ? 0 : pieces[low - 1].end
            let count = min(piece.end, range.upperBound) - position
            try body(piece, piece.offset + position - beginning, count)
            position += count
            low += 1
        }
    }
}

extension AudioClip {
    static func make(frames: Int, sampleRate: Double, channels: Int,
                     reader: (Range<Int>) throws -> [[Float]]) throws -> AudioClip {
        try validate(frames: frames, rate: sampleRate, channels: channels)
        let spool = try AudioSpool(sampleRate: sampleRate, channels: channels)
        for start in stride(from: 0, to: frames, by: 8_192) {
            try Task.checkCancellation()
            let range = start..<min(start + 8_192, frames)
            let planar = try reader(range)
            guard planar.count == channels, planar.allSatisfy({ $0.count == range.count }) else {
                throw AudioEditError.invalidFormat
            }
            var values = [Double](repeating: 0, count: range.count * channels)
            for channel in planar.indices {
                for frame in planar[channel].indices { values[frame * channels + channel] = Double(planar[channel][frame]) }
            }
            try spool.append(values)
        }
        return try spool.finish()
    }
}

extension AudioClip {
    /// Assemble timeline spans without decoding their samples or allocating intervening silence.
    static func joining(_ spans: [Self], sampleRate: Double, channels: Int) throws -> Self {
        var result = try Self.silence(frames: 0, sampleRate: sampleRate, channels: channels)
        var cues: [Cue] = []
        for span in spans {
            try Task.checkCancellation()
            guard span.channelCount == channels && span.sampleRate == sampleRate else { throw AudioEditError.incompatibleFormat }
            let start = result.frameCount
            guard span.frameCount <= Int.max / MemoryLayout<Double>.stride / channels - start else { throw AudioEditError.invalidFormat }
            span.visit(0..<span.frameCount) { piece, offset, count in
                result.pieces.append(Piece(data: piece.data, offset: offset, end: result.frameCount + count))
            }
            cues += span.cuePoints.map { $0.moved(to: start + $0.frame) }
        }
        result.cuePoints = cues
        return result
    }

    func keeping(_ ranges: [Range<Int>]) throws -> Self {
        var result = Self(sampleRate: sampleRate, channelCount: channelCount, pieces: [], sourceFormat: sourceFormat)
        var retainedCues = [Cue]()
        var last = 0
        for range in ranges {
            guard range.lowerBound >= last, range.upperBound <= frameCount else { throw AudioEditError.invalidRange }
            let destination = result.frameCount
            visit(range) { piece, offset, count in
                result.pieces.append(Piece(data: piece.data, offset: offset, end: result.frameCount + count))
            }
            retainedCues += cuePoints.filter { range.contains($0.frame) }.map {
                $0.moved(to: destination + $0.frame - range.lowerBound)
            }
            last = range.upperBound
        }
        if last == frameCount, let eof = cuePoints.first(where: { $0.frame == frameCount }) {
            retainedCues.append(eof.moved(to: result.frameCount))
        }
        let first = ranges.first(where: { !$0.isEmpty })?.lowerBound ?? 0
        result.sourceFormat?.advanceClock(by: first, from: sampleRate, to: sampleRate)
        result.cuePoints = retainedCues
        func retainedFrames(before frame: Int) -> Int {
            ranges.reduce(0) { $0 + max(0, min(frame, $1.upperBound) - $1.lowerBound) }
        }
        result.namedRanges = namedRanges.compactMap {
            $0.withFrames(retainedFrames(before: $0.frames.lowerBound)..<retainedFrames(before: $0.frames.upperBound))
        }
        return result
    }
}

extension AudioClip {
    func reinterpretingSampleRate(_ rate: Double) throws -> Self {
        try Self.validate(frames: frameCount, rate: rate, channels: channelCount)
        var result = Self(sampleRate: rate, channelCount: channelCount, pieces: pieces, sourceFormat: sourceFormat)
        result.sourceFormat?.advanceClock(from: sampleRate, to: rate)
        result.cuePoints = cuePoints
        result.namedRanges = namedRanges
        return result
    }
}
