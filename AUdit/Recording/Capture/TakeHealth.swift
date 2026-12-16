import Foundation
import Synchronization

/// The completion marker used to be an empty file. Its optional payload
/// describes the exact files that were closed, even when event history is off.
/// It never includes speech, captions or device identities.
struct TakeHealth: Codable, Sendable {
    let frames: Int
    let parts: Int
    let elapsed: Double
    let remainingBytes: Int64?
    let peak: Float
    let overloads: Int
    let interruption: String?

    /// Empty completion markers predate health records. A non-empty
    /// damaged record cannot prove completion for automatic removal.
    static func completed(in folder: URL, health: Self?) -> Bool {
        guard let marker = SaveDestination.Revision(at: folder.appending(path: "Finished")),
              !FileManager.default.fileExists(atPath: folder.appending(path: "Interrupted").path) else { return false }
        return marker.bytes == 0 || (health != nil && health?.interruption == nil)
    }

    static func read(in folder: URL) -> Self? {
        for name in ["Interrupted", "Finished"] {
            let url = folder.appending(path: name)
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true, (1...32_768).contains(info.fileSize ?? 0),
                  let data = try? Data(contentsOf: url), let item = try? JSONDecoder().decode(Self.self, from: data),
                  item.frames >= 0, item.parts >= 1, item.elapsed >= 0, item.peak >= 0 else { continue }
            return item
        }
        return nil
    }
}

/// The actor that captures a take and the independent recovery windows may
/// live on different executors. Reserve the path before scanning, copying or
/// pruning it. File operations never run under the mutex.
final class TakeUse: Sendable {
    private static let leases = Mutex<[URL: Int]>([:])
    private let key: URL

    private init(_ key: URL) { self.key = key }

    static func claim(_ folder: URL, exclusive: Bool = false) -> TakeUse? {
        let key = folder.resolvingSymlinksInPath().standardizedFileURL
        return leases.withLock { users in
            let count = users[key, default: 0]
            guard count >= 0, !exclusive || count == 0 else { return nil }
            users[key] = exclusive ? -1 : count + 1
            return TakeUse(key)
        }
    }

    deinit {
        Self.leases.withLock { users in
            let count = users[key, default: 0]
            users[key] = count > 1 ? count - 1 : nil
        }
    }
}
