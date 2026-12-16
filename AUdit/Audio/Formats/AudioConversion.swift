import AVFAudio
import Synchronization

extension AudioClip {
    func converted(toSampleRate rate: Double, channels: Int,
                   quality: EncoderSettings.ConversionQuality = .maximum) throws -> AudioClip {
        if rate == sampleRate, channels == channelCount { return self }
        guard rate.isFinite, rate > 0, rate <= Double(UInt32.max), channels > 0, channels <= Int(UInt16.max),
              channelCount <= Int(UInt16.max) else { throw AudioEditError.invalidFormat }
        guard let output = AVAudioFormat.interleavedPCM(rate: rate, channels: channels) else { throw AudioEditError.invalidFormat }
        let reader = try ConvertedPCMReader(clip: self, format: output, quality: quality)
        let buffer = try reader.makeBuffer()
        let spool = try AudioSpool(sampleRate: rate, channels: channels)
        while try reader.read(into: buffer) {
            let data = buffer.audioBufferList.pointee.mBuffers
            try spool.append(UnsafeRawBufferPointer(start: data.mData, count: Int(data.mDataByteSize)))
        }
        var result = try spool.finish()
        result.sourceFormat = sourceFormat
        result.sourceFormat?.advanceClock(from: sampleRate, to: rate)
        // A source speaker assignment refers to the old channel count. Drop it when conversion
        // changes that count.
        if channels != channelCount { result.sourceFormat?.channelLayout = nil }
        // Apply the same rate ratio to cue frames as to samples. The clamped endpoint accounts for
        // rounding in the converter's actual output length.
        func convertedFrame(_ frame: Int) -> Int {
            let scaled = (Double(frame) * rate / sampleRate).rounded()
            return min(result.frameCount, Int(exactly: scaled) ?? result.frameCount)
        }
        result.cuePoints = cuePoints.map { $0.moved(to: convertedFrame($0.frame)) }
        result.namedRanges = namedRanges.compactMap { $0.withFrames(convertedFrame($0.frames.lowerBound)..<convertedFrame($0.frames.upperBound)) }
        return result
    }
}

extension AVAudioFormat {
    static func interleavedPCM(rate: Double, channels: Int) -> AVAudioFormat? {
        guard rate.isFinite, rate > 0, (1...Int(UInt16.max)).contains(channels) else { return nil }
        if channels <= 2 {
            return AVAudioFormat(commonFormat: .pcmFormatFloat64, sampleRate: rate, channels: UInt32(channels), interleaved: true)
        }
        guard let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)) else { return nil }
        return AVAudioFormat(commonFormat: .pcmFormatFloat64, sampleRate: rate, interleaved: true, channelLayout: layout)
    }
}

/// Synchronous, single-consumer conversion. AVAudioConverter keeps its resampler state
/// across reads and can return a final, partially filled block when it reaches EOF.
final class ConvertedPCMReader {
    private let clip: AudioClip
    private let converter: AVAudioConverter
    private let cursor: ConversionCursor
    private let block: Int
    private var finished = false

    init(clip: AudioClip, format: AVAudioFormat, quality: EncoderSettings.ConversionQuality = .maximum) throws {
        guard let input = AVAudioFormat.interleavedPCM(rate: clip.sampleRate, channels: clip.channelCount),
              let converter = AVAudioConverter(from: input, to: format) else { throw AudioEditError.invalidFormat }
        self.clip = clip
        self.converter = converter
        block = max(1, min(8192, 1_048_576 / (MemoryLayout<Double>.stride * max(Int(format.channelCount), clip.channelCount))))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: UInt32(block)),
              buffer.mutableAudioBufferList.pointee.mBuffers.mData != nil else { throw AudioEditError.invalidFormat }
        cursor = ConversionCursor(buffer: buffer)
        converter.sampleRateConverterQuality = switch quality {
        case .maximum: AVAudioQuality.max.rawValue
        case .high: AVAudioQuality.high.rawValue
        case .medium: AVAudioQuality.medium.rawValue
        case .low: AVAudioQuality.low.rawValue
        }
        converter.downmix = true
    }

    func makeBuffer() throws -> AVAudioPCMBuffer {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: UInt32(block)) else {
            throw AudioEditError.invalidFormat
        }
        return buffer
    }

    func read(into buffer: AVAudioPCMBuffer) throws -> Bool {
        try Task.checkCancellation()
        guard !finished else { return false }
        guard buffer.frameCapacity > 0, buffer.format == converter.outputFormat else { throw AudioEditError.invalidFormat }
        var error: NSError?
        let status = converter.convert(to: buffer, error: &error) { [clip, block, cursor] requested, status in
            cursor.state.withLock { state -> AVAudioBuffer? in
                let count = min(Int(requested), block, clip.frameCount - state.position)
                guard count > 0 else { status.pointee = .endOfStream; return nil }
                // AVAudioConverter releases the previous input on its next input-block invocation.
                let chunk = state.buffer
                chunk.frameLength = UInt32(count)
                let samples = chunk.mutableAudioBufferList.pointee.mBuffers.mData!.assumingMemoryBound(to: Double.self)
                clip.copyInterleaved(state.position..<(state.position + count), to: samples)
                state.position += count
                status.pointee = .haveData
                return chunk
            }
        }
        if let error { throw error }
        finished = status == .endOfStream
        guard finished || (status == .haveData && buffer.frameLength > 0) else { throw AudioEditError.unreadableAudio }
        return buffer.frameLength > 0
    }
}

private final class ConversionCursor: Sendable {
    struct State {
        let buffer: AVAudioPCMBuffer
        var position = 0
    }
    let state: Mutex<State>
    init(buffer: sending AVAudioPCMBuffer) { state = Mutex(State(buffer: buffer)) }
}
