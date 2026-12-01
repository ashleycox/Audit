import Accelerate
import Foundation
import Synchronization

/// One immutable backing shared by clip pieces, clipboard contents and undo.
final class AudioSampleStore: Sendable {
    private struct Backing: Sendable {
        let id = UUID()
        let bytes: Data
        var packed: PackedPCM?
        var offset = 0
        var frames = 0
        var memory: AudioMemoryReservation?
    }

    private struct Channels: Sendable {
        let sourceCount: Int
        let indices: [Int]
        let contiguousStart: Int?

        init(sourceCount: Int, indices: [Int]) {
            self.sourceCount = sourceCount
            self.indices = indices
            let first = indices[0]
            contiguousStart = indices.elementsEqual(first..<(first + indices.count)) ? first : nil
        }
    }

    let id: UUID
    private let backing: Backing
    private let channels: Channels?

    init(_ bytes: Data, memory: AudioMemoryReservation? = nil) {
        backing = Backing(bytes: bytes, memory: memory)
        id = backing.id
        channels = nil
    }

    init(snapshot: Data, offset: Int, frames: Int, packing: PackedPCM, memory: AudioMemoryReservation? = nil) {
        backing = Backing(bytes: snapshot, packed: packing, offset: offset, frames: frames, memory: memory)
        id = backing.id
        channels = nil
    }

    func packedSamples(in range: Range<Int>, channelCount: Int) -> (packing: PackedPCM, bytes: Data)? {
        guard channels == nil, let packing = backing.packed, range.lowerBound >= 0, range.upperBound <= backing.frames else { return nil }
        let stride = channelCount * packing.width
        let start = backing.bytes.startIndex + backing.offset
        return (packing, backing.bytes[(start + range.lowerBound * stride)..<(start + range.upperBound * stride)])
    }

    /// Flatten successive channel choices onto the original backing. Distinct channel
    /// orders have separate waveform summaries and share decoded PCM cache blocks.
    init(selecting indices: [Int], from source: AudioSampleStore, channelCount: Int) {
        id = UUID()
        backing = source.backing
        if let prior = source.channels {
            channels = Channels(sourceCount: prior.sourceCount, indices: indices.map { prior.indices[$0] })
        } else {
            channels = Channels(sourceCount: channelCount, indices: indices)
        }
    }

    func copySamples(channel: Int, in range: Range<Int>, channelCount: Int, to destination: UnsafeMutablePointer<Float>) {
        let stride = channels?.sourceCount ?? channelCount
        let selected = channels?.indices[channel] ?? channel
        var output = destination
        withBlocks(in: range, channels: stride) { block in
            let frames = block.count / stride
            vDSP_vdpsp(block.baseAddress! + selected, vDSP_Stride(stride), output, 1, vDSP_Length(frames))
            output += frames
        }
    }

    func copyInterleaved(_ range: Range<Int>, channelCount: Int, to destination: UnsafeMutablePointer<Double>) {
        let stride = channels?.sourceCount ?? channelCount
        var output = destination
        withBlocks(in: range, channels: stride) { block in
            if let channels {
                let frames = block.count / stride
                if let first = channels.contiguousStart {
                    vDSP_mmovD(block.baseAddress! + first, output, vDSP_Length(channelCount), vDSP_Length(frames),
                               vDSP_Length(stride), vDSP_Length(channelCount))
                } else {
                    for (index, source) in channels.indices.enumerated() {
                        vDSP_mmovD(block.baseAddress! + source, output + index, 1, vDSP_Length(frames),
                                   vDSP_Length(stride), vDSP_Length(channelCount))
                    }
                }
                output += frames * channelCount
            } else {
                output.update(from: block.baseAddress!, count: block.count)
                output += block.count
            }
        }
    }

    private func withBlocks(in range: Range<Int>, channels: Int, _ consume: (UnsafeBufferPointer<Double>) -> Void) {
        guard !range.isEmpty else { return }
        // Bound decoded cache entries by sample count. Wide layouts therefore decode fewer frames
        // per cached block.
        let blockFrames = max(1, 8192 / channels)
        guard let packed = backing.packed else {
            backing.bytes.withUnsafeBytes { raw in
                let address = raw.baseAddress!.advanced(by: range.lowerBound * channels * 8)
                if Int(bitPattern: address).isMultiple(of: MemoryLayout<Double>.alignment) {
                    consume(.init(start: address.assumingMemoryBound(to: Double.self), count: range.count * channels))
                } else {
                    var values = [Double](repeating: 0, count: min(range.count, blockFrames) * channels)
                    for frame in stride(from: 0, to: range.count, by: blockFrames) {
                        let samples = min(blockFrames, range.count - frame) * channels
                        values.withUnsafeMutableBytes { bytes in
                            bytes.baseAddress!.copyMemory(from: address.advanced(by: frame * channels * 8), byteCount: samples * 8)
                        }
                        values.withUnsafeBufferPointer { consume(.init(rebasing: $0.prefix(samples))) }
                    }
                }
            }
            return
        }
        var frame = range.lowerBound
        while frame < range.upperBound {
            let index = frame / blockFrames
            let start = index * blockFrames
            let end = start + min(blockFrames, backing.frames - start)
            let samples = PCMBlockCache.samples(store: backing.id, index: index) {
                backing.bytes.withUnsafeBytes { raw in
                    packed.decode(raw.baseAddress!.advanced(by: backing.offset + start * channels * packed.width),
                                  count: (end - start) * channels)
                }
            }
            let upper = min(end, range.upperBound)
            samples.withUnsafeBufferPointer { buffer in
                consume(.init(rebasing: buffer[((frame - start) * channels)..<((upper - start) * channels)]))
            }
            frame = upper
        }
    }
}

/// A fixed number of decoded blocks is shared by all open documents. Misses decode outside the lock.
private enum PCMBlockCache {
    private struct Entry: Sendable {
        let store: UUID
        let index: Int
        let samples: [Double]
    }
    private static let slots = Mutex([Entry?](repeating: nil, count: 128))

    static func samples(store: UUID, index: Int, decode: () -> [Double]) -> [Double] {
        // A cache slot can be shared by different source blocks. Match both the backing identity
        // and block index before using it.
        let slot = (store.hashValue &+ index) & 127
        if let hit = slots.withLock({ $0[slot] }), hit.store == store, hit.index == index { return hit.samples }
        let values = decode()
        if values.count <= 8192 {
            slots.withLock { $0[slot] = Entry(store: store, index: index, samples: values) }
        }
        return values
    }
}

/// Limits retained small processing results across all documents, clipboard and undo snapshots.
final class AudioMemoryReservation: Sendable {
    private static let available = Mutex(32 * 1024 * 1024)
    private let reserved = Mutex(0)

    func extend(by bytes: Int) -> Bool {
        reserved.withLock { held in
            guard bytes <= 1024 * 1024 - held else { return false }
            return Self.available.withLock { available in
                guard bytes <= available else { return false }
                available -= bytes
                held += bytes
                return true
            }
        }
    }

    deinit {
        let count = reserved.withLock { $0 }
        Self.available.withLock { $0 += count }
    }
}
