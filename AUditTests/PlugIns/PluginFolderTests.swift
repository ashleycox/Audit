import Foundation
import Testing
@testable import AUdit

struct PluginFolderTests {
    @Test func selectedFolderPersistsAndGrantsOnlyTheRequestedBundle() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let selected = root.appending(path: "Selected")
        let bundle = selected.appending(path: "Example.vst3")
        let other = root.appending(path: "SelectedElsewhere/Hidden.vst3")
        try manager.createDirectory(at: bundle, withIntermediateDirectories: true)
        try manager.createDirectory(at: other, withIntermediateDirectories: true)
        // The symlink sits inside the granted folder but points at a bundle outside it. Resolving the
        // location must enforce the folder boundary on the destination.
        try manager.createSymbolicLink(at: selected.appending(path: "Outside.vst3"), withDestinationURL: other)
        let suite = "plugin-folders-test-" + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let store = PluginFolders(suite: suite)
        try await store.add(selected)
        try await store.add(selected)
        let locations = await store.locations()
        #expect(locations.count == 1)
        let fresh = PluginFolders(suite: suite)
        let persisted = await fresh.locations()
        #expect(persisted.count == 1 && persisted.first?.available == true)
        let inside = try await fresh.workerLocation(for: bundle.resolvingSymlinksInPath().path)
        #expect(inside.bookmark != nil)
        let outside = try await fresh.workerLocation(for: other.resolvingSymlinksInPath().path)
        #expect(outside.bookmark == nil)
        await #expect(throws: PluginError.self) {
            try await fresh.workerLocation(for: selected.resolvingSymlinksInPath().appending(path: "Outside.vst3").path)
        }
        let worker = try WorkerPluginGrant(inside, arguments: ["scan", inside.path])
        #expect(worker.arguments.count == 4)
        #expect(try Data(contentsOf: #require(worker.file)) == inside.bookmark)
        worker.remove()
        await fresh.remove(try #require(persisted.first?.id))
        #expect(await fresh.locations().isEmpty)
    }
}
