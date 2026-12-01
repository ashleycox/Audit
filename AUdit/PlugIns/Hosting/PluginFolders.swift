import Foundation
import Security

/// Persistent read-only bookmarks stay in the host. A worker gets a separate
/// ephemeral bookmark for the single plug-in bundle selected for that invocation.
actor PluginFolders {
    static let shared = PluginFolders()

    struct Location: Identifiable, Sendable {
        let id: UUID
        let path: String
        let available: Bool
    }
    struct WorkerLocation: Sendable {
        var path: String
        var bookmark: Data?
    }
    private struct Entry: Codable {
        var id: UUID
        var paths: [String]
        var bookmark: Data
        var scoped: Bool
    }
    private struct Lease {
        let url: URL
        let active: Bool
        func end() { if active { url.stopAccessingSecurityScopedResource() } }
    }

    private let defaults: UserDefaults
    private let key = "plugins.authorizedVST3Folders.v1"
    private let sandboxed: Bool
    private var entries: [Entry]

    init(suite: String? = nil) {
        let preferences = suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        defaults = preferences
        let task = SecTaskCreateFromSelf(nil)
        sandboxed = task.flatMap { SecTaskCopyValueForEntitlement($0, "com.apple.security.app-sandbox" as CFString, nil) } as? Bool ?? false
        entries = preferences.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    func add(_ url: URL) throws {
        let active = url.startAccessingSecurityScopedResource()
        defer { if active { url.stopAccessingSecurityScopedResource() } }
        let path = canonical(url).path
        guard (try url.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true else {
            throw PluginError.failed("Choose the folder containing your VST3 plug-ins.")
        }
        let data = try bookmark(url, scoped: sandboxed)
        if let index = entries.firstIndex(where: { $0.paths.contains(path) }) {
            entries[index].bookmark = data
            entries[index].scoped = sandboxed
        } else { entries.append(Entry(id: UUID(), paths: [path], bookmark: data, scoped: sandboxed)) }
        save()
    }

    func remove(_ id: UUID) { entries.removeAll { $0.id == id }; save() }

    func locations() -> [Location] {
        entries.indices.map { index in
            do {
                let lease = try resolve(index)
                defer { lease.end() }
                return Location(id: entries[index].id, path: lease.url.path, available: true)
            } catch {
                return Location(id: entries[index].id, path: entries[index].paths.last ?? "Unknown folder", available: false)
            }
        }
    }

    func candidates() throws -> [URL] {
        let libraries = FileManager.default.urls(for: .libraryDirectory, in: [.localDomainMask, .userDomainMask])
        var paths = Set<URL>()
        for root in libraries {
            try collect(in: root.appending(path: "Audio/Plug-Ins/VST3"), into: &paths)
        }
        for index in entries.indices {
            try Task.checkCancellation()
            guard let lease = try? resolve(index) else { continue }
            defer { lease.end() }
            try collect(in: lease.url, into: &paths)
        }
        return paths.sorted { $0.path < $1.path }
    }

    func workerLocation(for path: String) throws -> WorkerLocation {
        let requested = URL(fileURLWithPath: path).standardizedFileURL
        for index in entries.indices {
            let history = entries[index].paths
            let lease: Lease
            do { lease = try resolve(index) }
            catch {
                if history.contains(where: { relative(requested, under: URL(fileURLWithPath: $0)) != nil }) { throw error }
                continue
            }
            defer { lease.end() }
            let now = canonical(lease.url)
            // Accept paths saved before a folder moved by remapping their relative suffix onto the
            // current bookmark. Check containment again after resolving symlinks.
            let roots = [now] + history.map { URL(fileURLWithPath: $0) }
            for root in roots {
                guard let suffix = relative(requested, under: root) else { continue }
                let target = canonical(suffix.reduce(now) { $0.appending(path: $1) })
                guard relative(target, under: now) != nil, target.pathExtension.lowercased() == "vst3" else {
                    throw PluginError.failed("The plug-in is outside the folder selected for VST3 access.")
                }
                let data = try target.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
                return WorkerLocation(path: target.path, bookmark: data)
            }
        }
        return WorkerLocation(path: path, bookmark: nil)
    }

    private func canonical(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath() }

    private func relative(_ child: URL, under parent: URL) -> [String]? {
        let parts = child.standardizedFileURL.pathComponents
        let base = parent.standardizedFileURL.pathComponents
        guard parts.count >= base.count, parts.starts(with: base) else { return nil }
        return Array(parts.dropFirst(base.count))
    }

    private func collect(in root: URL, into paths: inout Set<URL>) throws {
        if root.pathExtension.lowercased() == "vst3" { paths.insert(canonical(root)); return }
        guard let items = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return }
        let base = canonical(root)
        while let file = items.nextObject() as? URL {
            try Task.checkCancellation()
            guard file.pathExtension.lowercased() == "vst3" else { continue }
            items.skipDescendants()
            let target = canonical(file)
            if relative(target, under: base) != nil { paths.insert(target) }
        }
    }

    private func resolve(_ index: Int) throws -> Lease {
        let entry = entries[index]
        let options: URL.BookmarkResolutionOptions = entry.scoped ? [.withSecurityScope, .withoutUI, .withoutMounting] : [.withoutUI, .withoutMounting]
        var stale = false
        let url = try URL(resolvingBookmarkData: entry.bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
        let active = url.startAccessingSecurityScopedResource()
        guard !entry.scoped || active else { throw PluginError.failed("Choose the VST3 folder again to renew access.") }
        do {
            let current = canonical(url).path
            // | !entries[index].paths.contains(current) | Refresh both the bookmark and path
            // history when a chosen directory moves. Projects can keep resolving inserts recorded
            // with an earlier absolute path.
            if stale || !entries[index].paths.contains(current) {
                entries[index].bookmark = try bookmark(url, scoped: entry.scoped)
                if !entries[index].paths.contains(current) { entries[index].paths.append(current) }
                save()
            }
            return Lease(url: url, active: active)
        } catch {
            if active { url.stopAccessingSecurityScopedResource() }
            throw error
        }
    }

    private func bookmark(_ url: URL, scoped: Bool) throws -> Data {
        let options: URL.BookmarkCreationOptions = scoped ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess] : [.withoutImplicitSecurityScope]
        return try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: key) }
    }
}

struct WorkerPluginGrant {
    let arguments: [String]
    let file: URL?

    init(_ location: PluginFolders.WorkerLocation, arguments: [String]) throws {
        var args = arguments
        args[1] = location.path
        if let data = location.bookmark {
            let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            args.append(contentsOf: ["--bundle-bookmark", url.path])
            file = url
        } else { file = nil }
        self.arguments = args
    }

    func remove() { if let file { try? FileManager.default.removeItem(at: file) } }
}
