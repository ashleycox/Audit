import Darwin
import Foundation
import Synchronization

/// Only the service queue communicates with the helper or waits for it. The
/// render callback uses two SPSC rings and atomic counters, even after a crash.
final class LiveVSTBridge: @unchecked Sendable {
    let input: LiveVSTRing
    let output: LiveVSTRing
    let missing = Atomic<Int>(0)
    let failed = Atomic<Bool>(false)
    let lastRoundTripNanoseconds = Atomic<UInt64>(0)
    /// Total latency at the negotiated processing rate. The worker
    /// already delays its output by the plug-in's own reported latency.
    let latencySeconds: Double
    private var buffering: LiveVSTDelay
    private let blockSize: Int
    let original: PluginInsert
    private let stopRequested = Atomic<Bool>(false)
    private let wake = DispatchSemaphore(value: 0)
    private let wakePending = Atomic(false)
    private let requestedEditor = Atomic<UInt32>(0)
    private let shortcutObserver = Mutex<Task<Void, Never>?>(nil)
    private let finished = DispatchGroup()
    private let process: Process
    private let socket: Int32
    private let stateURL: URL

    @concurrent static func open(_ insert: PluginInsert, rate: Double, renderFrames: Int = 256) async throws -> LiveVSTBridge {
        try await PluginHealth.shared.require(insert.descriptor)
        guard let executable = Bundle.main.url(forAuxiliaryExecutable: "AUditPlugInHost") else {
            throw PluginError.unavailable("VST3 host")
        }
        guard let path = insert.descriptor.vstPath else { throw PluginError.unavailable(insert.descriptor.name) }
        let location = try await PluginFolders.shared.workerLocation(for: path)
        return try LiveVSTBridge(insert: insert, rate: rate, renderFrames: renderFrames, executable: executable, location: location)
    }

    init(insert: PluginInsert, rate: Double, renderFrames: Int, executable: URL, location: PluginFolders.WorkerLocation? = nil) throws {
        guard (1_000...768_000).contains(rate) else { throw AudioEditError.invalidFormat }
        guard let path = insert.descriptor.vstPath, let id = insert.descriptor.vstClass else {
            throw PluginError.unavailable(insert.descriptor.name)
        }
        original = insert
        stateURL = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appendingPathExtension("json")
        try JSONEncoder().encode(insert).write(to: stateURL, options: .atomic)
        var pair: [Int32] = [-1, -1]
        var keep = false
        let temporary = stateURL
        defer {
            if !keep {
                if pair[0] >= 0 { Darwin.close(pair[0]) }
                try? FileManager.default.removeItem(at: temporary)
            }
        }
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw POSIXError(.EIO) }
        socket = pair[0]
        var enabled: Int32 = 1
        guard setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0 else {
            Darwin.close(pair[1]); throw POSIXError(.EIO)
        }
        _ = fcntl(pair[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(pair[1], F_SETFD, FD_CLOEXEC)
        let peer = FileHandle(fileDescriptor: pair[1], closeOnDealloc: true)
        let helper = Process()
        helper.executableURL = executable
        let grant = try WorkerPluginGrant(location ?? .init(path: path, bookmark: nil), arguments: ["live", path, id, stateURL.path, String(rate)])
        defer { grant.remove() }
        helper.arguments = grant.arguments
        helper.standardInput = peer
        helper.standardOutput = peer
        helper.standardError = FileHandle.nullDevice
        process = helper
        try helper.run()
        try peer.close()
        do {
            let connection = pair[0]
            var greeting = [UInt32](repeating: 0, count: 3)
            try greeting.withUnsafeMutableBytes { try VSTWorker.transfer(connection, data: $0, writing: false, timeout: 8_000) }
            guard greeting[0] == 0x41554C31, (32...512).contains(greeting[1]) else { throw PluginError.failed("The live VST3 worker could not initialize.") }
            blockSize = Int(greeting[1])
            let delay = try LiveVSTDelay(renderFrames: renderFrames, packetFrames: blockSize)
            buffering = delay
            latencySeconds = (Double(greeting[2]) + Double(delay.frames)) / rate
            let capacity = max(4096, 2 * delay.frames)
            input = LiveVSTRing(capacity: capacity)
            output = LiveVSTRing(capacity: capacity)
            keep = true
        } catch {
            VSTWorker.terminate(helper)
            throw error
        }
        finished.enter()
        DispatchQueue(label: "audio.live-vst", qos: .userInteractive).async { [self] in
            defer { finished.leave() }
            service()
        }
    }

    /// This method is called only by the custom AU's render block.
    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        guard !failed.load(ordering: .acquiring), !stopRequested.load(ordering: .acquiring) else {
            left.update(repeating: 0, count: frames)
            right.update(repeating: 0, count: frames)
            return
        }
        let accepted = input.push(left, right, frames: frames)
        guard accepted == frames else {
            // A gap in the worker's input would move every subsequent wet
            // sample onto a different frame. End that monitor path and
            // report the failure. The independent dry take keeps recording.
            missing.wrappingAdd(frames - accepted, ordering: .relaxed)
            failed.store(true, ordering: .releasing)
            requestStop()
            left.update(repeating: 0, count: frames)
            right.update(repeating: 0, count: frames)
            return
        }
        let late = buffering.render(output, left: left, right: right, count: frames)
        if late > 0 { missing.wrappingAdd(late, ordering: .relaxed) }
        if input.available >= blockSize, output.capacity - output.available >= blockSize { wakeService() }
    }

    // Coalesce notifications while the worker is busy. Only the worker ever waits.
    private func wakeService() {
        if !wakePending.exchange(true, ordering: .acquiringAndReleasing) { wake.signal() }
    }

    func requestEditor(vendor: Bool, window: HostedEditorWindow?) {
        if let id = original.descriptor.vstClass {
            let state = stateURL
            shortcutObserver.withLock { task in
                if task == nil { task = Task { await VSTEditorShortcuts.observe(state: state, classID: id, window: window) } }
            }
        }
        requestedEditor.store(vendor ? UInt32.max : UInt32.max - 1, ordering: .releasing)
        wakeService()
    }

    func requestStop() {
        stopRequested.store(true, ordering: .releasing)
        wakeService()
    }

    func stop() -> PluginInsert {
        requestStop()
        finished.wait()
        var saved = (try? JSONDecoder().decode(PluginInsert.self, from: Data(contentsOf: stateURL))) ?? original
        saved.channelTarget = original.channelTarget
        return saved
    }

    deinit { shortcutObserver.withLock { $0?.cancel() }; Darwin.close(socket); try? FileManager.default.removeItem(at: stateURL) }

    private func service() {
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: blockSize * 2)
        defer { buffer.deallocate() }
        do {
            while !stopRequested.load(ordering: .acquiring) {
                let editor = requestedEditor.exchange(0, ordering: .acquiringAndReleasing)
                if editor != 0 { try send(editor) }
                let frames = blockSize
                guard input.available >= frames, output.capacity - output.available >= frames else {
                    wake.wait()
                    _ = wakePending.exchange(false, ordering: .acquiringAndReleasing)
                    continue
                }
                // Socket transfer belongs to the service queue. Use a preallocated interleaved
                // block to send and receive without involving the render callback.
                let count = input.pop(buffer, frames: frames)
                let began = DispatchTime.now().uptimeNanoseconds
                try send(UInt32(count))
                let bytes = UnsafeMutableRawBufferPointer(start: buffer, count: count * 2 * MemoryLayout<Float>.stride)
                try VSTWorker.transfer(socket, data: bytes, writing: true, timeout: 1000)
                try VSTWorker.transfer(socket, data: bytes, writing: false, timeout: 1000)
                lastRoundTripNanoseconds.store(DispatchTime.now().uptimeNanoseconds - began, ordering: .relaxed)
                _ = output.push(buffer, frames: count)
            }
            try send(0)
            let deadline = ContinuousClock.now + .seconds(2)
            while process.isRunning && ContinuousClock.now < deadline { usleep(2_000) }
            if process.isRunning { throw PluginError.failed("The live VST3 worker did not close.") }
            guard process.terminationStatus == 0 else { throw PluginError.failed("The live VST3 worker exited unexpectedly.") }
        } catch {
            failed.store(true, ordering: .releasing)
            VSTWorker.terminate(process)
        }
    }

    private func send(_ header: UInt32) throws {
        var header = header
        try withUnsafeMutableBytes(of: &header) { try VSTWorker.transfer(socket, data: $0, writing: true, timeout: 1000) }
    }

}
