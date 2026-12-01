import Darwin
import Foundation
import Synchronization

/// Audio is exchanged only while an offline producer is pulling. Cancellation can wake a
/// blocking socket operation without taking the playback graph's processing lock.
final class VSTOfflineCancellation: Sendable {
    let connection: FileHandle
    let process: Process
    private let closed = Atomic(false)

    init(connection: FileHandle, process: Process) {
        self.connection = connection
        self.process = process
    }

    func cancel() {
        guard !closed.exchange(true, ordering: .acquiringAndReleasing) else { return }
        shutdown(connection.fileDescriptor, SHUT_RDWR)
        let process = process
        DispatchQueue.global(qos: .utility).async { VSTWorker.terminate(process) }
    }

    func completed() { closed.store(true, ordering: .releasing) }
    deinit { cancel() }
}

/// A single consumer pulls planar Float32, matching the file and live VST3 hosts' public
/// sample format. The plug-in retains its own offline process context until the stream ends.
final class VSTOfflineReader {
    private let source: (Int) throws -> [[Float]]
    let cancellation: VSTOfflineCancellation
    private let channels: Int
    private let side: Int?
    private let latency: Int
    private let maximum: Int
    private let tail: Int
    private let measureTail: Bool
    private let silenceWindow: Int
    private var received = 0
    private var processed = 0
    private var ended = false
    private var finished = false
    private var dry: PendingAudioSamples
    private var ready: PendingAudioSamples
    private var quiet: PendingAudioSamples
    private var packet: [Float]

    static func open(insert: PluginInsert, rate: Double, channels: Int, includeTail: Bool,
                     source: @escaping (Int) throws -> [[Float]]) async throws -> VSTOfflineReader {
        guard let executable = Bundle.main.url(forAuxiliaryExecutable: "AUditPlugInHost"),
              let path = insert.descriptor.vstPath, let id = insert.descriptor.vstClass else { throw PluginError.unavailable(insert.descriptor.name) }
        guard (1...64).contains(channels), rate.isFinite, rate > 0, rate <= Double(UInt32.max),
              insert.channelTarget?.index == nil || channels == 2 else { throw AudioEditError.invalidFormat }
        let location = try await PluginFolders.shared.workerLocation(for: path)
        try Task.checkCancellation()
        let settings = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: settings) }
        let bytes = try JSONEncoder().encode(insert)
        guard FileManager.default.createFile(atPath: settings.path, contents: bytes, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        let grant = try WorkerPluginGrant(location, arguments: ["offline-stream", path, id, settings.path, String(rate), String(channels)])
        defer { grant.remove() }

        var pair: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw POSIXError(.EIO) }
        let connection = FileHandle(fileDescriptor: pair[0], closeOnDealloc: true)
        let peer = FileHandle(fileDescriptor: pair[1], closeOnDealloc: true)
        var enabled: Int32 = 1
        guard setsockopt(pair[0], SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0,
              fcntl(pair[0], F_SETFD, FD_CLOEXEC) == 0, fcntl(pair[1], F_SETFD, FD_CLOEXEC) == 0 else { throw POSIXError(.EIO) }
        let process = Process()
        process.executableURL = executable
        process.arguments = grant.arguments
        process.standardInput = peer
        process.standardOutput = peer
        process.standardError = FileHandle.nullDevice
        try process.run()
        let cancellation = VSTOfflineCancellation(connection: connection, process: process)
        do {
            try peer.close()
            let greeting = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                var words = [UInt32](repeating: 0, count: 4)
                try words.withUnsafeMutableBytes { try VSTWorker.transfer(connection.fileDescriptor, data: $0, writing: false, timeout: nil) }
                guard words[0] == 0x41554F31, words[1] == 4096 else { throw PluginError.failed("The offline VST3 worker could not initialize.") }
                return words
            } onCancel: { cancellation.cancel() }
            return VSTOfflineReader(source: source, cancellation: cancellation, channels: channels, side: insert.channelTarget?.index,
                                   rate: rate, greeting: greeting, includeTail: includeTail)
        } catch {
            cancellation.cancel()
            try Task.checkCancellation()
            throw error
        }
    }

    private init(source: @escaping (Int) throws -> [[Float]], cancellation: VSTOfflineCancellation,
                 channels: Int, side: Int?, rate: Double, greeting: [UInt32], includeTail: Bool) {
        self.source = source
        self.cancellation = cancellation
        self.channels = channels
        self.side = side
        maximum = Int(greeting[1])
        latency = Int(greeting[2])
        let reported = includeTail ? greeting[3] : 0
        measureTail = includeTail && reported == 0
        tail = (measureTail || reported == .max) ? Int(ceil(30 * rate)) : Int(reported)
        silenceWindow = Int(ceil(rate))
        dry = PendingAudioSamples(channels: 1)
        ready = PendingAudioSamples(channels: channels)
        quiet = PendingAudioSamples(channels: channels)
        packet = Array(repeating: 0, count: maximum * channels)
    }

    deinit { cancellation.cancel() }

    func read(_ count: Int) throws -> [[Float]] {
        guard count >= 0 else { throw AudioEditError.invalidRange }
        do {
            while ready.count < count && !finished {
                try Task.checkCancellation()
                try advance()
            }
            return ready.take(count)
        } catch {
            cancellation.cancel()
            try Task.checkCancellation()
            throw error
        }
    }

    private func advance() throws {
        let input = ended ? Array(repeating: [], count: channels) : try source(maximum)
        guard input.count == channels, let supplied = input.first?.count, supplied <= maximum,
              input.allSatisfy({ $0.count == supplied }), received <= Int.max - supplied else { throw AudioEditError.invalidFormat }
        received += supplied
        ended = supplied < maximum
        // Flush enough frames for both the requested tail and the plug-in's delay. The reported
        // delay is consumed before output frames can be returned.
        guard received <= Int.max - tail - latency else { throw AudioEditError.invalidRange }
        let frames = ended ? min(maximum, received + tail + latency - processed) : maximum
        guard received > 0, frames > 0 else { try finish(); return }

        if let side, supplied > 0 { dry.append([input[1 - side]], range: 0..<supplied) }
        for ch in 0..<channels where supplied > 0 {
            packet.withUnsafeMutableBufferPointer { target in
                input[side ?? ch].withUnsafeBufferPointer { target.baseAddress!.advanced(by: ch * supplied).update(from: $0.baseAddress!, count: supplied) }
            }
        }
        try exchange(frames: frames, supplied: supplied)
        let previous = processed
        processed += frames
        var cursor = 0
        while cursor < frames {
            let end = min(cursor + 256, frames)
            let first = min(end, max(cursor, latency - previous))
            if first < end {
                let n = end - first
                var wet = (0..<channels).map { ch in Array(packet[(ch * frames + first)..<(ch * frames + end)]) }
                let position = previous + first - latency
                var keep = n
                if ended, measureTail {
                    let required = min(n, max(0, received - position))
                    while keep > required, !wet.contains(where: { abs($0[keep - 1]) > 0.000001 }) { keep -= 1 }
                }
                if let side {
                    var preserved = dry.take(n)[0]
                    preserved += repeatElement(0, count: n - preserved.count)
                    wet[1 - side] = preserved
                }
                if keep > 0 {
                    if quiet.count > 0 { ready.append(quiet.take(quiet.count)) }
                    ready.append(wet, range: 0..<keep)
                }
                if keep < n {
                    quiet.append(wet, range: keep..<n)
                    if quiet.count >= silenceWindow { try finish(); return }
                }
            }
            cursor = end
        }
        if ended && processed == received + tail + latency { try finish() }
    }

    private func transfer(_ data: UnsafeMutableRawBufferPointer, writing: Bool) throws {
        try VSTWorker.transfer(cancellation.connection.fileDescriptor, data: data, writing: writing, timeout: nil)
    }

    private func send(_ words: [UInt32]) throws {
        var words = words
        try words.withUnsafeMutableBytes { try transfer($0, writing: true) }
    }

    private func exchange(frames: Int, supplied: Int) throws {
        try send([UInt32(frames), UInt32(supplied)])
        try packet.withUnsafeMutableBytes { data in
            try transfer(.init(rebasing: data[..<(supplied * channels * MemoryLayout<Float>.stride)]), writing: true)
        }
        var reply = [UInt32](repeating: 0, count: 2)
        try reply.withUnsafeMutableBytes { try transfer($0, writing: false) }
        guard reply == [0x41554F33, UInt32(frames)] else { throw PluginError.failed("The VST3 worker returned an invalid audio packet.") }
        try packet.withUnsafeMutableBytes { data in
            try transfer(.init(rebasing: data[..<(frames * channels * MemoryLayout<Float>.stride)]), writing: false)
        }
    }

    private func finish() throws {
        try send([0, 0])
        var reply: UInt32 = 0
        try withUnsafeMutableBytes(of: &reply) { try transfer($0, writing: false) }
        guard reply == 0x41554F32 else { throw PluginError.failed("The VST3 worker returned an incomplete render.") }
        finished = true
        cancellation.completed()
    }
}
