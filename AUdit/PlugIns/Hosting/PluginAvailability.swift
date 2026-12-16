import AVFAudio

extension PluginCatalog {
    /// Probe only saved plug-ins. VST3 code is inspected in the worker and only from installed or authorised locations.
    @concurrent static func unavailable(in descriptors: Set<PluginDescriptor>) async throws -> Set<PluginDescriptor> {
        var missing = Set<PluginDescriptor>()
        // Cache the class IDs for each scanned bundle during this check. One VST3 bundle can
        // provide several saved effects.
        var classes = [String: Set<String>]()
        let folders = PluginFolders.shared
        let candidates: Set<String>
        if descriptors.contains(where: { $0.vstPath != nil }) {
            candidates = Set(try await folders.candidates().map(\.path))
        } else {
            candidates = []
        }

        for descriptor in descriptors {
            try Task.checkCancellation()
            if await PluginHealth.shared.blocked(descriptor) {
                missing.insert(descriptor)
                continue
            }
            guard let path = descriptor.vstPath else {
                var component = descriptor.component
                if component.componentType == 0 || component.componentSubType == 0 || component.componentManufacturer == 0
                    || AudioComponentFindNext(nil, &component) == nil {
                    missing.insert(descriptor)
                }
                continue
            }
            let location = try? await folders.workerLocation(for: path)
            guard let location, candidates.contains(URL(fileURLWithPath: location.path).standardizedFileURL.resolvingSymlinksInPath().path),
                  let classID = descriptor.vstClass else {
                missing.insert(descriptor)
                continue
            }
            if classes[location.path] == nil {
                do {
                    let encoded = try await VSTWorker.run(["scan", path], timeout: .seconds(8))
                    let available = try JSONDecoder().decode([VSTWorker.Entry].self, from: encoded)
                    classes[location.path] = Set(available.map(\.id))
                } catch {
                    try Task.checkCancellation()
                    classes[location.path] = []
                }
            }
            if classes[location.path]?.contains(classID) != true { missing.insert(descriptor) }
        }
        return missing
    }
}
