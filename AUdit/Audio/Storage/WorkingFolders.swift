import Foundation
import Security
import Synchronization

enum WorkingFolders {
    private static let leases = Mutex<[Data: URL]>([:])

    private static let sandboxed: Bool = {
        let task = SecTaskCreateFromSelf(nil)
        return task.flatMap { SecTaskCopyValueForEntitlement($0, "com.apple.security.app-sandbox" as CFString, nil) } as? Bool ?? false
    }()

    static func bookmark(for directory: URL) throws -> Data {
        try directory.bookmarkData(options: sandboxed ? [.withSecurityScope] : [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func resolve(_ bookmark: Data) throws -> URL {
        guard !bookmark.isEmpty else {
            throw ToolFailure.problem("Locate the project folder on this Mac in Project Settings before writing.")
        }
        return try leases.withLock { open in
            if let url = open[bookmark] { return url }
            var stale = false
            let options: URL.BookmarkResolutionOptions = sandboxed ? [.withoutUI, .withoutMounting, .withSecurityScope] : [.withoutUI, .withoutMounting]
            let url = try URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
            // Open spool files and active takes can outlive a folder preference change.
            if url.startAccessingSecurityScopedResource() { open[bookmark] = url }
            return url
        }
    }

    @concurrent static func displayPath(for bookmark: Data) async throws -> String {
        let url = try resolve(bookmark)
        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true,
              FileManager.default.isWritableFile(atPath: url.path) else { throw CocoaError(.fileWriteNoPermission) }
        return url.path(percentEncoded: false)
    }

    @concurrent static func selectedFolderBookmark(_ directory: URL) async throws -> Data {
        try bookmark(for: directory)
    }

    /// Capture the bookmark at the operation boundary. Child tasks, including
    /// parallel track renders, inherit it. Concurrent projects never change
    /// one another's destination or send a UserDefaults object to a worker.
    @TaskLocal private static var projectScratch: Data?

    @discardableResult @MainActor static func task<Result: Sendable>(in defaults: UserDefaults,
                                                 _ operation: @escaping @MainActor () async -> Result) -> Task<Result, Never> {
        $projectScratch.withValue(defaults.data(forKey: "scratchFolder")) {
            Task { await operation() }
        }
    }

    static func scratch() -> URL {
        let bookmark = projectScratch ?? UserDefaults.standard.data(forKey: "scratchFolder")
        return availableScratch(bookmark) ?? FileManager.default.temporaryDirectory
    }

    static func scratch(in defaults: UserDefaults) -> URL {
        availableScratch(defaults.data(forKey: "scratchFolder")) ?? FileManager.default.temporaryDirectory
    }

    private static func availableScratch(_ bookmark: Data?) -> URL? {
        guard let bookmark,
              let directory = try? resolve(bookmark),
              (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              FileManager.default.isWritableFile(atPath: directory.path) else { return nil }
        return directory
    }

    static func takes(in defaults: UserDefaults = .standard, create: Bool = true) throws -> URL {
        try takes(bookmark: defaults.data(forKey: "takesFolder"), create: create)
    }

    static func takes(bookmark: Data?, create: Bool) throws -> URL {
        let parent: URL
        if let bookmark {
            parent = try resolve(bookmark)
            // A cached security-scoped URL may outlive its drive. Never
            // recreate a missing mount point to start a new take.
            guard try parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw CocoaError(.fileNoSuchFile)
            }
        }
        else {
            parent = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: create).appending(path: "AUdit")
        }
        // Keep recoverable takes in a distinct directory beneath the configured location. The
        // caller can resolve that path for inspection without creating it.
        let root = parent.appending(path: "Recorded Takes", directoryHint: .isDirectory)
        if create { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
        return root
    }

    @concurrent static func space(bookmark: Data?, recording: Bool) async throws -> String {
        let url: URL
        var usingFallback = false
        if recording {
            if let bookmark { url = try resolve(bookmark) }
            else { url = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false) }
        } else {
            let selected = availableScratch(bookmark)
            usingFallback = bookmark != nil && selected == nil
            url = selected ?? FileManager.default.temporaryDirectory
        }
        let capacity = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        let available = capacity.map { $0.formatted(.byteCount(style: .file)) + " available" } ?? "Free space unavailable"
        return usingFallback ? "System temporary folder, " + available : available
    }

    static func checkSpace(_ url: URL, defaults: UserDefaults = .standard) throws {
        let minimum = min(1_000_000, max(0, defaults.integer(forKey: "minimumRecordingSpaceMB")))
        guard minimum > 0 else { return }
        if let available = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           available < Int64(minimum) * 1_000_000 {
            throw TimelineFailure.invalid("The recording disk has less than \(minimum.formatted()) MB free. Free space or choose another recording folder.")
        }
    }
}
