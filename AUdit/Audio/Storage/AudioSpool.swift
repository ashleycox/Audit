import Darwin
import Foundation

/// Short results stay resident under a shared budget. A larger result spills once, in order.
final class AudioSpool {
    private let sampleRate: Double
    private let channelCount: Int
    private let scratch: () throws -> URL
    private var memory: AudioMemoryReservation? = AudioMemoryReservation()
    private var buffer = Data()
    private var file: FileHandle?
    private var frameCount = 0
    private var finished = false

    init(sampleRate: Double, channels: Int, diskBacked: Bool = false, scratch: @escaping () throws -> URL = { WorkingFolders.scratch() }) throws {
        try AudioClip.validate(frames: 0, rate: sampleRate, channels: channels)
        self.sampleRate = sampleRate
        channelCount = channels
        self.scratch = scratch
        if diskBacked { memory = nil }
    }

    func append(_ values: UnsafeRawBufferPointer) throws {
        let stride = channelCount * MemoryLayout<Double>.stride
        guard !finished, values.count.isMultiple(of: stride), values.count / stride <= Int.max / stride - frameCount else {
            throw AudioEditError.invalidFormat
        }
        guard !values.isEmpty else { return }
        if let memory, memory.extend(by: values.count) {
            buffer.append(values.bindMemory(to: UInt8.self))
        } else {
            // Spill once when the shared memory budget cannot accept another block. Transfer the
            // existing bytes first so the file remains in frame order.
            do {
                if file == nil {
                    let handle = try AudioScratchFile.create(in: scratch())
                    try handle.write(contentsOf: buffer)
                    AudioWorkMetrics.current?.wroteScratch(buffer.count)
                    file = handle
                    buffer = Data()
                    self.memory = nil
                }
                guard let file else { throw CocoaError(.fileWriteUnknown) }
                try file.write(contentsOf: values)
            } catch {
                // Poison the whole operation even if the failed write
                // was the first spill. Never return the in-memory prefix.
                finished = true
                file = nil
                throw error
            }
            AudioWorkMetrics.current?.wroteScratch(values.count)
        }
        frameCount += values.count / stride
    }

    func append(_ values: [Double]) throws { try values.withUnsafeBytes { try append($0) } }

    /// Recursive expressions read completed frames without disturbing the append position.
    func readFrames(_ range: Range<Int>) throws -> [Double] {
        guard !finished, range.lowerBound >= 0, range.upperBound <= frameCount else { throw AudioEditError.invalidRange }
        var result = [Double](repeating: 0, count: range.count * channelCount)
        guard !result.isEmpty else { return result }
        let first = range.lowerBound * channelCount * 8
        try result.withUnsafeMutableBytes { destination in
            if let file {
                var consumed = 0
                while consumed < destination.count {
                    let count = pread(file.fileDescriptor, destination.baseAddress! + consumed,
                                      destination.count - consumed, off_t(first + consumed))
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { throw AudioEditError.unreadableAudio }
                    consumed += count
                }
            } else {
                buffer.withUnsafeBytes { source in
                    destination.baseAddress!.copyMemory(from: source.baseAddress! + first, byteCount: destination.count)
                }
            }
        }
        return result
    }

    func finish() throws -> AudioClip {
        guard !finished else { throw AudioEditError.invalidFormat }
        finished = true
        let store: AudioSampleStore
        if let file {
            let count = frameCount * channelCount * MemoryLayout<Double>.stride
            store = AudioSampleStore(try AudioScratchFile.mapAndClose(file, expectedBytes: count))
        } else {
            store = AudioSampleStore(buffer, memory: memory)
            buffer = Data()
            memory = nil
        }
        return AudioClip(store: store, frames: frameCount, rate: sampleRate, channels: channelCount)
    }
}
