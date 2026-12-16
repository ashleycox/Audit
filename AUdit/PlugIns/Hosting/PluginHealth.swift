import AVFAudio
import Foundation

extension PluginDescriptor {
    /// A preferred editor follows a VST class across Macs. The local
    /// catalogue still distinguishes two installed copies of the binary.
    var editorID: String { vstClass.map { "vst3." + $0 } ?? id }
    var bundleID: String { vstPath ?? id }
}

/// Scan results, failures and exclusions are machine state. Never publish
/// them in a template, shortcut file or project preference domain.
actor PluginHealth {
    static let shared = PluginHealth()
    private static let key = "plugins.localHealth.v1"
    enum State: String, Codable, Sendable {
        case enabled = "Enabled", unavailable = "Unavailable", failed = "Failed", excluded = "Excluded"
    }
    struct Record: Identifiable, Codable, Equatable, Sendable {
        let descriptor: PluginDescriptor
        var version: String
        var stamp: String
        var state: State
        var failure: String?
        var id: String { descriptor.id }
    }

    struct Candidate: Sendable {
        let descriptor: PluginDescriptor
        let version: String
        let stamp: String
        var id: String { descriptor.bundleID }
    }
    enum Scan: Sendable {
        case changed, all, retry(Record)
    }
    struct Source: Sendable {
        let candidates: @Sendable () async throws -> [Candidate]
        let probe: @Sendable (Candidate, Bool) async throws -> [PluginDescriptor]
        static let installed = Source(candidates: PluginHealth.candidates, probe: PluginHealth.probe)
    }

    private let defaults: UserDefaults
    private let source: Source
    private var records: [String: Record]
    private var pending: Task<[Record], Error>?
    private var ticket = UUID()

    init(suite: String? = nil, source: Source = .installed) {
        let prefs = suite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        self.defaults = prefs
        self.source = source
        let saved = prefs.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Record].self, from: $0) } ?? []
        records = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    private func save() {
        if let data = try? JSONEncoder().encode(Array(records.values)) { defaults.set(data, forKey: Self.key) }
    }
    func list() -> [Record] {
        records.values.sorted {
            let order = $0.descriptor.name.localizedStandardCompare($1.descriptor.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    func exclude(_ item: Record) {
        guard var current = records[item.id] else { return }
        current.state = .excluded
        records[item.id] = current
        save()
    }

    func failure(_ descriptor: PluginDescriptor, message: String) {
        guard var item = records[descriptor.id], item.state == .enabled else { return }
        item.failure = String(message.prefix(1024))
        item.state = .failed
        records[descriptor.id] = item
        save()
    }

    func blocked(_ descriptor: PluginDescriptor) -> Bool {
        guard let item = records[descriptor.id] else { return false }
        return item.state == .excluded || item.state == .failed
    }
    func require(_ descriptor: PluginDescriptor) throws {
        if blocked(descriptor) {
            throw PluginError.failed("Check \(descriptor.name) in Effects & Plug-ins settings before loading it.")
        }
    }

    /// Scanning one invalid binary must not abort the catalogue or prompt
    /// again each time an effect picker opens. Coalesce simultaneous callers.
    typealias Progress = @MainActor @Sendable (Int, Int, String) -> Void

    func scan(_ mode: Scan = .changed, progress: Progress? = nil) async throws -> [Record] {
        if case .changed = mode, let pending { return try await pending.value }
        let previous = pending, id = UUID()
        let work = Task {
            _ = try? await previous?.value
            try Task.checkCancellation()
            return try await perform(mode, progress: progress)
        }
        pending = work
        ticket = id
        defer { if ticket == id { pending = nil } }
        // An explicit scan owns the probe it starts. Cancelling a
        // subscriber to a shared scan must not stop another caller's work.
        guard progress != nil else { return try await work.value }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: { work.cancel() }
    }

    private func perform(_ mode: Scan, progress: Progress?) async throws -> [Record] {
        let candidates = try await source.candidates()
        let target: Record?
        if case .retry(let item) = mode { target = item } else { target = nil }
        let before = Dictionary(grouping: records.values, by: { $0.descriptor.bundleID })
        var result = records
        // A disappeared binary still needs a row so the user can see its
        // previous version and retry it after restoring the installation.
        let present = Set(candidates.map(\.id))
        for (id, item) in records where !present.contains(item.descriptor.bundleID) {
            guard item.state != .excluded || target?.id == id, target == nil || target?.id == id else { continue }
            result[id]?.state = .unavailable
        }
        for (index, candidate) in candidates.enumerated() {
            try Task.checkCancellation()
            if let progress, target == nil {
                await progress(index, candidates.count, candidate.descriptor.name)
                try Task.checkCancellation()
            }
            if let target, candidate.id != target.descriptor.bundleID { continue }
            let old = before[candidate.id] ?? []
            if target == nil, !old.isEmpty {
                if old.allSatisfy({ $0.state == .excluded }) { continue }
                if case .changed = mode, old.allSatisfy({ $0.stamp == candidate.stamp && $0.state != .unavailable }) { continue }
            }
            do {
                let verify = target != nil || old.contains { $0.state == .failed }
                let entries = try await source.probe(candidate, verify)
                guard !entries.isEmpty else { throw PluginError.failed("No audio effects were found in the bundle.") }
                let found = Set(entries.map(\.id))
                for prior in old where !found.contains(prior.id) {
                    if prior.descriptor.vstPath != nil && prior.descriptor.vstClass == nil { result[prior.id] = nil }
                    else if prior.state != .excluded { result[prior.id]?.state = .unavailable }
                }
                for descriptor in entries {
                    if let target, target.descriptor.vstClass != nil, target.id != descriptor.id { continue }
                    let prior = records[descriptor.id]
                    let disabled = prior?.state == .excluded && target?.id != descriptor.id
                    result[descriptor.id] = Record(descriptor: descriptor, version: candidate.version, stamp: candidate.stamp,
                                                   state: disabled ? .excluded : .enabled, failure: prior?.failure)
                }
            } catch {
                try Task.checkCancellation()
                let affected = target.map { [$0.descriptor] } ?? (old.isEmpty ? [candidate.descriptor] : old.map(\.descriptor))
                for descriptor in affected {
                    guard records[descriptor.id]?.state != .excluded || target?.id == descriptor.id else { continue }
                    result[descriptor.id] = Record(descriptor: descriptor, version: candidate.version, stamp: candidate.stamp,
                                                   state: .failed, failure: String(error.localizedDescription.prefix(1024)))
                }
            }
        }
        try Task.checkCancellation()
        // An exclusion made while a different item was probed wins over its
        // stale result. No caller can accidentally re-enable it by rescanning.
        for item in records.values where item.state == .excluded && item.id != target?.id { result[item.id] = item }
        if result != records { records = result; save() }
        return list()
    }

    /// Enumerate only registered Audio Units and VST bundles discovered
    /// under the standard or explicitly authorised roots. A saved path alone
    /// never authorises loading or rescanning a binary.
    private static func candidates() async throws -> [Candidate] {
        var entries: [Candidate] = []
        let manager = AVAudioUnitComponentManager.shared()
        for kind in [kAudioUnitType_Effect, kAudioUnitType_MusicEffect] {
            let query = AudioComponentDescription(componentType: kind, componentSubType: 0, componentManufacturer: 0,
                                                  componentFlags: 0, componentFlagsMask: 0)
            for item in manager.components(matching: query) {
                let component = item.audioComponentDescription
                guard !LiveVSTAudioUnit.isMonitorComponent(component) else { continue }
                let descriptor = PluginDescriptor(name: item.name, manufacturer: item.manufacturerName, type: component.componentType,
                                                  subtype: component.componentSubType, vendor: component.componentManufacturer)
                entries.append(.init(descriptor: descriptor, version: item.versionString, stamp: item.versionString))
            }
        }
        for url in try await PluginFolders.shared.candidates() {
            let info = Bundle(url: url)?.infoDictionary
            let version = info?["CFBundleShortVersionString"] as? String ?? info?["CFBundleVersion"] as? String ?? "Unknown"
            let binary = url.appending(path: "Contents/MacOS")
            let descriptor = PluginDescriptor(name: url.deletingPathExtension().lastPathComponent, manufacturer: "", vstPath: url.path)
            var stamp = version + "|" + (info?["CFBundleVersion"] as? String ?? "")
            var urls = [url, binary]
            if let name = info?["CFBundleExecutable"] as? String, !name.contains("/"), name != ".." {
                urls.append(binary.appending(path: name))
            }
            for item in urls {
                let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                stamp += "|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values?.fileSize ?? 0)"
            }
            entries.append(.init(descriptor: descriptor, version: version, stamp: stamp))
        }
        return entries
    }

    private static func probe(_ candidate: Candidate, verify: Bool) async throws -> [PluginDescriptor] {
        let item = candidate.descriptor
        guard let path = item.vstPath else {
            if verify { _ = try await AVAudioUnit.instantiate(with: item.component, options: [.loadOutOfProcess]) }
            return [item]
        }
        let data = try await VSTWorker.run(["scan", path], timeout: .seconds(8))
        return try JSONDecoder().decode([VSTWorker.Entry].self, from: data).map {
            PluginDescriptor(name: $0.name, manufacturer: $0.vendor, vstPath: path, vstClass: $0.id)
        }
    }
}
