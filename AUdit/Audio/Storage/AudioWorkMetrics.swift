import Synchronization

/// Optional per-workload counters for background verification. File I/O stays on worker threads.
final class AudioWorkMetrics: Sendable {
    // Bind a collector only for the workload that wants measurements. Uninstrumented jobs can write
    // audio without updating any shared counters.
    @TaskLocal static var current: AudioWorkMetrics?
    struct Counts: Sendable {
        var scratchPCMBytes = 0
        var sourceClones = 0
    }
    private let storage = Mutex(Counts())

    var counts: Counts { storage.withLock { $0 } }
    func wroteScratch(_ bytes: Int) { storage.withLock { $0.scratchPCMBytes += bytes } }
    func clonedSource() { storage.withLock { $0.sourceClones += 1 } }
}
