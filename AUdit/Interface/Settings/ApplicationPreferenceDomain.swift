import Foundation

/// Foundation ignores addSuite(named:) for the current bundle. AppStorage,
/// export and capture must nevertheless read the same inherited values. Give
/// open projects one private search-list domain, containing only known app
/// preferences. Its contents are never serialised with a project.
@MainActor final class ApplicationPreferenceDomain {
    private static weak var active: ApplicationPreferenceDomain?
    static func shared() -> ApplicationPreferenceDomain {
        if let active { return active }
        let domain = ApplicationPreferenceDomain()
        active = domain
        return domain
    }

    let name = "AUdit.inherited." + UUID().uuidString
    private let application = UserDefaults.standard
    private let schema: ProjectPreferenceSchema
    private let writer: UserDefaults
    private var observer: NSObjectProtocol?
    private var snapshot = NSDictionary()

    private init() {
        schema = ProjectPreferenceSchema(SettingEntry.catalogue(in: .standard))
        writer = UserDefaults(suiteName: name)!
        refresh()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
            object: application, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        // Read explicitly saved values only. Registered defaults already
        // participate in every UserDefaults search list.
        guard let bundle = Bundle.main.bundleIdentifier else { return }
        let source = application.persistentDomain(forName: bundle) ?? [:]
        var filtered = source.filter { schema.accepts($0.key, value: $0.value) }
        // Recovery also runs from a project. Retention is always the machine's
        // policy. Do not duplicate unrelated global state such as shortcuts.
        for key in ["pointer.dragThreshold", "pointer.edgeSpeed", "pointer.reverseScroll"] {
            filtered[key] = source[key] as? NSNumber
        }
        for key in SettingEntry.recordingSharedKeys { filtered[key] = source[key] }
        filtered["archivedTakeRetention"] = source["archivedTakeRetention"] as? Int
        for encoding in AudioEncoding.allCases {
            let key = EncoderSettings.key(encoding)
            filtered[key] = source[key] as? Data
        }
        guard !snapshot.isEqual(to: filtered) else { return }
        snapshot = filtered as NSDictionary
        writer.setPersistentDomain(filtered, forName: name)
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        writer.removePersistentDomain(forName: name)
    }
}
