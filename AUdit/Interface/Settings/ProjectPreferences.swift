import Foundation

/// A separate search domain lets AppStorage, non-UI readers and the audio
/// transport see the same values. Only explicit choices go into the package.
/// Removing a key resumes live inheritance, even with two projects open.
@MainActor final class ProjectPreferences {
    private let domain = "AUdit.project." + UUID().uuidString
    let defaults: UserDefaults
    private var observer: NSObjectProtocol?
    private var loading = false
    private var last = NSDictionary()
    private var references: [String: UUID] = [:]
    private let local: UserDefaults
    private static let folders: Set<String> = ["scratchFolder", "takesFolder", "exportOutputFolder"]
    var changed: ((Data?) -> Void)?

    init(application: UserDefaults = .standard, suite: String? = nil) {
        local = application
        // The generated suite identifier is always a valid non-reserved name.
        defaults = UserDefaults(suiteName: domain)!
        if let inherited = suite ?? Bundle.main.bundleIdentifier { defaults.addSuite(named: inherited) }
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
            object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish() }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        defaults.removePersistentDomain(forName: domain)
    }

    private lazy var keys = Set(SettingEntry.catalogue(in: defaults).filter {
        $0.pane != .shortcuts && $0.option == nil && $0.key != WarningPreference.voiceOverShortcut.rawValue
    }.map(\.key))

    private func accepts(_ key: String) -> Bool {
        keys.contains(key) || key.hasPrefix("plugin.editor.")
    }

    private var values: [String: Any] {
        (defaults.persistentDomain(forName: domain) ?? [:]).filter { accepts($0.key) }
    }

    func overrides(_ entry: SettingEntry) -> Bool {
        let key = entry.encoder.map { "encoder.defaults." + $0.rawValue } ?? entry.key
        return last[key] != nil || references[key] != nil
    }

    func reset(_ entries: [SettingEntry]) {
        loading = true
        for entry in entries {
            let key = entry.encoder.map { "encoder.defaults." + $0.rawValue } ?? entry.key
            references[key] = nil
            defaults.removeObject(forKey: key)
        }
        loading = false
        publish()
    }

    func load(_ data: Data?) {
        loading = true
        references.removeAll()
        var incoming = data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
        incoming = incoming.filter { accepts($0.key) }
        // A bookmark is a local capability. Never export it or trust bookmark
        // bytes supplied by another editor in a project file.
        for key in Self.folders {
            let id = (incoming.removeValue(forKey: key) as? String).flatMap(UUID.init(uuidString:))
            if let id {
                references[key] = id
                incoming[key] = local.data(forKey: "projectFolder." + id.uuidString)
            }
        }
        defaults.setPersistentDomain(incoming, forName: domain)
        last = values as NSDictionary
        loading = false
    }

    private func publish() {
        guard !loading else { return }
        var saved = values
        guard !last.isEqual(to: saved) else { return }
        for key in Self.folders {
            if let bookmark = saved[key] as? Data {
                if bookmark != last[key] as? Data || references[key] == nil {
                    let id = UUID()
                    local.set(bookmark, forKey: "projectFolder." + id.uuidString)
                    references[key] = id
                }
            } else if last[key] != nil { references[key] = nil }
        }
        last = saved as NSDictionary
        for (key, reference) in references { saved[key] = reference.uuidString }
        if saved.isEmpty { changed?(nil) }
        else if let data = try? PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0) {
            changed?(data)
        }
    }
}
