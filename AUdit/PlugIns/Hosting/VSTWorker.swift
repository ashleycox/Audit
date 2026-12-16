import Foundation

enum VSTWorker {
    struct Entry: Decodable { let name: String; let vendor: String; let id: String }
    struct Parameter: Decodable, Identifiable { let id: String; let name: String; let value: Double }

    @concurrent static func run(_ arguments: [String], timeout: Duration? = nil) async throws -> Data {
        guard let executable = Bundle.main.url(forAuxiliaryExecutable: "AUditPlugInHost") else {
            throw PluginError.unavailable("VST3 host")
        }
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        guard FileManager.default.createFile(atPath: temp.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? FileManager.default.removeItem(at: temp) }
        // Capture helper output in a temporary file while awaiting exit. The helper can finish even
        // if its output would have exceeded a pipe buffer.
        let handle = try FileHandle(forWritingTo: temp)
        defer { try? handle.close() }
        guard arguments.count >= 2 else { throw PluginError.failed("Missing VST3 operation or plug-in.") }
        let location = try await PluginFolders.shared.workerLocation(for: arguments[1])
        let grant = try WorkerPluginGrant(location, arguments: arguments)
        defer { grant.remove() }
        let task = Process()
        task.executableURL = executable
        task.arguments = grant.arguments
        task.standardOutput = handle
        task.standardError = FileHandle.nullDevice
        let (exit, signal) = AsyncStream<Void>.makeStream()
        task.terminationHandler = { _ in signal.finish() }
        try Task.checkCancellation()
        try task.run()
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    for await _ in exit {}
                    try Task.checkCancellation()
                }
                if let timeout {
                    group.addTask {
                        try await Task.sleep(for: timeout)
                        throw PluginError.failed("The VST3 plug-in stopped responding.")
                    }
                }
                defer { group.cancelAll() }
                _ = try await group.next()
            }
        } catch {
            terminate(task)
            throw error
        }
        let data = try Data(contentsOf: temp)
        guard task.terminationStatus == 0 else {
            throw PluginError.failed(String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "The VST3 plug-in stopped unexpectedly.")
        }
        return data
    }

    static func edit(_ insert: PluginInsert, vendor: Bool, window: HostedEditorWindow?) async throws -> PluginInsert {
        try await PluginHealth.shared.require(insert.descriptor)
        guard let path = insert.descriptor.vstPath, let id = insert.descriptor.vstClass else { throw PluginError.unavailable(insert.descriptor.name) }
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONEncoder().encode(insert).write(to: url)
        let bindings = Task { await VSTEditorShortcuts.observe(state: url, classID: id, window: window) }
        defer { bindings.cancel() }
        _ = try await run([vendor ? "editor" : "parameters", path, id, url.path])
        var updated = try JSONDecoder().decode(PluginInsert.self, from: Data(contentsOf: url))
        updated.channelTarget = insert.channelTarget
        return updated
    }
}

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }
