import Accelerate
import AVFAudio
import Foundation

enum PluginRenderer {
    static func instantiate(_ insert: PluginInsert) async throws -> AVAudioUnit {
        try await PluginHealth.shared.require(insert.descriptor)
        let unit: AVAudioUnit
        do {
            unit = try await AVAudioUnit.instantiate(with: insert.descriptor.component, options: [.loadOutOfProcess])
        } catch {
            try Task.checkCancellation()
            await PluginHealth.shared.failure(insert.descriptor, message: error.localizedDescription)
            throw error
        }
        if let bytes = insert.state,
           let state = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any] {
            unit.auAudioUnit.fullStateForDocument = state
        }
        // Restore the full document state first. Explicitly saved parameter values then override
        // the restored state for the addresses still provided by this unit.
        if let tree = unit.auAudioUnit.parameterTree {
            for (key, value) in insert.parameters {
                if let address = UInt64(key), let parameter = tree.parameter(withAddress: address) {
                    parameter.value = AUValue(value)
                }
            }
        }
        return unit
    }

    struct Stage {
        let insert: PluginInsert
        let index: Int
        let owner: String?

        func failure(_ error: any Error) -> any Error {
            if error is CancellationError || Task.isCancelled { return CancellationError() }
            guard let owner, !(error is StageFailure) else { return error }
            return StageFailure(errorDescription: "\(owner), insert \(index + 1), \(insert.descriptor.name). \(error.localizedDescription)")
        }
    }

    private struct StageFailure: LocalizedError { let errorDescription: String? }

    @concurrent static func render(_ clip: AudioClip, inserts: [PluginInsert], includeTails: Bool = false,
                                   owner: String? = nil) async throws -> AudioClip {
        let active = inserts.filter { !$0.bypassed }
        guard clip.frameCount > 0, let first = active.first else { return clip }
        var position = 0
        var read: (Int) throws -> [[Float]] = { count in
            let end = position + min(count, clip.frameCount - position)
            defer { position = end }
            return (0..<clip.channelCount).map { clip.samples(channel: $0, in: position..<end) }
        }
        var workers: [VSTOfflineCancellation] = []
        read = try await reader(for: inserts, owner: owner, source: read, rate: clip.sampleRate,
                                channels: clip.channelCount, includeTails: includeTails, workers: &workers)
        let cancellations = workers
        // If every active stage targets the same side, the other channel never needs Float32
        // conversion. Preserve its exact original samples when assembling the result.
        let singleSide = first.channelTarget?.index.flatMap { side in
            active.allSatisfy { $0.channelTarget?.index == side } ? side : nil
        }
        var result = try await withTaskCancellationHandler {
            let spool = try AudioSpool(sampleRate: clip.sampleRate, channels: clip.channelCount)
            let block = 4096
            var interleaved = [Double](repeating: 0, count: block * clip.channelCount)
            var written = 0
            while true {
                try Task.checkCancellation()
                let audio = try read(block)
                let n = audio[0].count
                guard n > 0 else { break }
                try interleaved.withUnsafeMutableBufferPointer { buffer in
                    let dest = buffer.baseAddress!
                    if let side = singleSide {
                        // The untouched channel retains the original Float64 values, including
                        // sub-Float32 detail. After the source ends, its tail is digital silence.
                        let dry = min(n, max(0, clip.frameCount - written))
                        if dry > 0 { clip.copyInterleaved(written..<(written + dry), to: dest) }
                        if dry < n { (dest + dry * 2).update(repeating: 0, count: (n - dry) * 2) }
                        vDSP_vspdp(audio[side], 1, dest + side, 2, vDSP_Length(n))
                    } else {
                        for ch in audio.indices { vDSP_vspdp(audio[ch], 1, dest + ch, vDSP_Stride(clip.channelCount), vDSP_Length(n)) }
                    }
                    try spool.append(UnsafeRawBufferPointer(start: dest, count: n * clip.channelCount * MemoryLayout<Double>.stride))
                }
                written += n
            }
            guard written >= clip.frameCount, includeTails || written == clip.frameCount else { throw AudioEditError.unreadableAudio }
            return try spool.finish()
        } onCancel: { for worker in cancellations { worker.cancel() } }
        result.cuePoints = clip.cuePoints
        result.sourceFormat = clip.sourceFormat
        return result
    }

    static func reader(for inserts: [PluginInsert], owner: String?, source: @escaping AudioBlockReader,
                       rate: Double, channels: Int, includeTails: Bool, workers: inout [VSTOfflineCancellation]) async throws -> AudioBlockReader {
        var input = source
        for (index, insert) in inserts.enumerated() where !insert.bypassed {
            try Task.checkCancellation()
            let stage = Stage(insert: insert, index: index, owner: owner)
            do {
                let next: AudioBlockReader
                if insert.descriptor.vstPath != nil {
                    try await PluginHealth.shared.require(insert.descriptor)
                    let effect = try await VSTOfflineReader.open(insert: insert, rate: rate, channels: channels,
                                                                 includeTail: includeTails, source: input)
                    workers.append(effect.cancellation)
                    next = effect.read
                } else {
                    let unit = try await instantiate(insert)
                    let effect = try NativeEffectReader(input, unit: unit, side: insert.channelTarget?.index, rate: rate,
                                                       channels: channels, includeTail: includeTails)
                    next = effect.read
                }
                input = { count in
                    do { return try next(count) }
                    catch { throw stage.failure(error) }
                }
            } catch { throw stage.failure(error) }
        }
        return input
    }
}
