import Foundation

/// A separate search domain lets AppStorage, non-UI readers and the audio
/// transport see the same values. Only explicit choices go into the package.
/// Removing a key resumes live inheritance, even with two projects open.
@MainActor final class ProjectPreferences {
    /// Recreate the same search list on the capture actor without sending
    /// a mutable Foundation object across the actor boundary.
    struct Domain: Sendable {
        let name: String
        let inherited: String?

        func open() -> UserDefaults {
            let store = UserDefaults(suiteName: name)!
            if let inherited { store.addSuite(named: inherited) }
            return store
        }
    }
    /// Only the main-actor editing domain participates in library writes.
    /// Background readers use the value snapshot in their own search list.
    private static let owners = NSMapTable<UserDefaults, ProjectPreferences>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .weakMemory)
    static func owner(of defaults: UserDefaults) -> ProjectPreferences? { owners.object(forKey: defaults) }
    func storedValue(_ key: String) -> Any? { last[key] }
    private(set) var effects = ProjectEffectLibrary()
    private let inheritedDomain: ApplicationPreferenceDomain?
    let domain: Domain
    let defaults: UserDefaults
    private var observer: NSObjectProtocol?
    private var loading = false
    private var last = NSDictionary()
    private var references: [String: UUID] = [:]
    let local: UserDefaults
    private static let folders = ProjectPreferenceSchema.folders
    var changed: ((Data?) -> Void)?

    init(application: UserDefaults = .standard, suite: String? = nil) {
        local = application
        inheritedDomain = suite == nil && application === UserDefaults.standard ? ApplicationPreferenceDomain.shared() : nil
        domain = Domain(name: "AUdit.project." + UUID().uuidString, inherited: suite ?? inheritedDomain?.name)
        defaults = domain.open()
        Self.owners.setObject(self, forKey: defaults)
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
            object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.publish() }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        defaults.removePersistentDomain(forName: domain.name)
    }

    private lazy var schema = ProjectPreferenceSchema(SettingEntry.catalogue(in: defaults))

    private var values: [String: Any] {
        (defaults.persistentDomain(forName: domain.name) ?? [:]).filter { schema.accepts($0.key, value: $0.value) }
    }

    /// Older project files stored a whole encoder profile. A live editor can
    /// still write one too. Convert both at the project boundary so all readers,
    /// including background exports, resolve the same inherited fields.
    private func extractProfiles(_ dictionary: inout [String: Any], migrating: Bool) -> Bool {
        var converted = false
        for format in AudioEncoding.allCases {
            let key = EncoderSettings.key(format)
            guard let raw = dictionary.removeValue(forKey: key) else { continue }
            converted = true
            guard let updated = EncoderSettings.decoded(raw as? Data, for: format) else { continue }
            var patch = ProjectEncoderOverrides.decode(dictionary[ProjectEncoderOverrides.key(format)] as? Data,
                                                        format: format) ?? ProjectEncoderOverrides(format: format)
            let base = EncoderSettings.defaults(for: format, in: local)
            patch.record(updated, against: migrating ? nil : patch.applying(to: base))
            patch.write(to: &dictionary)
        }
        return converted
    }

    // An effect may start from an inherited user preset. Save the chosen
    // parameters too, so a different Mac's same-named preset cannot replace it.
    private func captureDependencies(in dictionary: inout [String: Any]) -> Bool {
        var updated = false
        for effect in EffectDefinition.all {
            let key = "effect.start." + effect.title
            guard let choice = dictionary[key] as? String, choice != last[key] as? String else { continue }
            if choice == "last" {
                // Last applied is a separate slot. Taking a snapshot must
                // never modify an explicitly named preset or its parameters.
                let applied = "effect.last." + effect.title
                if dictionary[applied] == nil, let value = local.dictionary(forKey: applied),
                   schema.accepts(applied, value: value) {
                    dictionary[applied] = value
                    updated = true
                }
                continue
            }
            guard choice.hasPrefix("preset.") else { continue }
            let name = String(choice.dropFirst("preset.".count))
            let presets = "effect.presets." + effect.title
            var stored = dictionary[presets] as? [String: [String: Double]] ?? [:]
            guard stored[name] == nil,
                  let parameters = EffectPresetStore.userPresets(for: effect, defaults: local)[name]
                    ?? EffectPresetStore.factory(for: effect)[name],
                  schema.accepts(presets, value: [name: parameters]) else { continue }
            stored[name] = parameters
            dictionary[presets] = stored
            updated = true
        }
        return updated
    }

    /// A missing capability must mask the parent's destination. The empty
    /// bookmark cannot be resolved as a file URL, so existing export and
    /// recording validation require a deliberate new destination.
    func needsLocalFolder(_ key: String) -> Bool {
        references[key] != nil && defaults.data(forKey: key)?.isEmpty == true
    }

    func selectFolder(_ bookmark: Data, for key: String) {
        guard Self.folders.contains(key), !bookmark.isEmpty else { return }
        guard needsLocalFolder(key), let id = references[key] else {
            defaults.set(bookmark, forKey: key)
            return
        }
        // Rebinding on a second Mac must keep the project's original reference
        // valid on the first Mac. No document write is needed for this change.
        local.set(bookmark, forKey: "projectFolder." + id.uuidString)
        loading = true
        defaults.set(bookmark, forKey: key)
        last = values as NSDictionary
        loading = false
    }

    func overrides(key: String) -> Bool { last[key] != nil || references[key] != nil }

    func overrides(_ entry: SettingEntry) -> Bool {
        guard let format = entry.encoder else { return overrides(key: entry.key) }
        guard let patch = ProjectEncoderOverrides.read(format, in: defaults) else { return false }
        return entry.option.map { patch.fields.contains($0.id) } ?? !patch.fields.isEmpty
    }

    func canPin(_ entry: SettingEntry) -> Bool {
        if entry.encoder != nil || entry.deliveryFormat != nil { return true }
        guard let value = defaults.object(forKey: entry.key) ?? entry.factory else { return false }
        return schema.accepts(entry.key, value: value)
    }

    func pin(_ entry: SettingEntry) {
        guard canPin(entry) else { return }
        if ProjectEffectLibrary.pinStartingPreset(entry, in: self) { return }
        if let format = entry.deliveryFormat {
            DeliverySpecification.saved(for: format, in: defaults).save(for: format, in: defaults)
            return
        }
        if let format = entry.encoder {
            var patch = ProjectEncoderOverrides.read(format, in: defaults) ?? ProjectEncoderOverrides(format: format)
            let current = EncoderSettings.defaults(for: format, in: defaults)
            if let option = entry.option { patch.pin(option, from: current) }
            else { patch.record(current, against: nil) }
            if let data = try? JSONEncoder().encode(patch) {
                defaults.set(data, forKey: ProjectEncoderOverrides.key(format))
            }
        } else if let value = defaults.object(forKey: entry.key) ?? entry.factory, schema.accepts(entry.key, value: value) {
            defaults.set(value, forKey: entry.key)
        }
    }

    var explicitValues: [String: Any] { values }

    /// One domain update prevents observers and the document undo history
    /// from seeing a succession of half-applied settings.
    func replaceValues(_ replacements: [String: Any]) {
        loading = true
        // No unchecked field should enter the live domain, even temporarily.
        // Callers supply resolved local bookmarks here, never a project file.
        let checked = replacements.filter { schema.accepts($0.key, value: $0.value) }
        defaults.setPersistentDomain(checked, forName: domain.name)
        loading = false
        publish()
    }

    /// Undo only the settings the review touched. Retain original local
    /// folder identifiers so undo on a second Mac restores even a missing
    /// destination without inventing a new permission.
    func restoration(for entries: [SettingEntry]) -> @MainActor () -> Void {
        let fields = entries.filter { $0.option != nil }
        let profiles = Dictionary(grouping: fields, by: \.encoder)
        var patches = [AudioEncoding: ProjectEncoderOverrides]()
        for case let format? in profiles.keys {
            patches[format] = ProjectEncoderOverrides.read(format, in: defaults)
        }
        let keys = Set(entries.filter { $0.option == nil }.map { entry in
            entry.encoder.map(ProjectEncoderOverrides.key) ?? entry.key
        })
        let previous = values.filter { keys.contains($0.key) }
        let folders = references.filter { keys.contains($0.key) }
        return { [weak self] in
            guard let self else { return }
            var domainValues = self.defaults.persistentDomain(forName: self.domain.name) ?? [:]
            for case let format? in profiles.keys {
                var current = ProjectEncoderOverrides.read(format, in: self.defaults) ?? .init(format: format)
                for option in (profiles[format] ?? []).compactMap(\.option) {
                    current.restore(option, from: patches[format])
                }
                current.write(to: &domainValues)
            }
            for key in keys {
                domainValues[key] = previous[key]
                self.references[key] = folders[key]
            }
            self.loading = true
            self.defaults.setPersistentDomain(domainValues, forName: self.domain.name)
            self.loading = false
            self.publish(force: true, restoring: Set(folders.keys))
        }
    }

    func reset(_ entries: [SettingEntry]) {
        loading = true
        let oldReferences = references
        var domainValues = defaults.persistentDomain(forName: domain.name) ?? [:]
        for entry in entries {
            if let format = entry.encoder {
                let key = ProjectEncoderOverrides.key(format)
                if let option = entry.option, var patch = ProjectEncoderOverrides.decode(domainValues[key] as? Data, format: format) {
                    patch.inherit(option)
                    patch.write(to: &domainValues)
                } else { domainValues[key] = nil }
            } else {
                references[entry.key] = nil
                domainValues[entry.key] = nil
            }
        }
        defaults.setPersistentDomain(domainValues, forName: domain.name)
        loading = false
        publish(force: oldReferences != references)
    }

    func load(_ data: Data?) {
        loading = true
        references.removeAll()
        var incoming = data.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
        _ = extractProfiles(&incoming, migrating: true)
        // Older versions used the application's key in both domains.
        // Only the project's explicitly stored pins belong to the project.
        if let legacy = incoming.removeValue(forKey: CommandHistory.personalKey) as? String,
           incoming[CommandHistory.projectKey] == nil {
            incoming[CommandHistory.projectKey] = legacy
        }
        // The schema validates the entire list together. Remove only the
        // retired command before validation so the other pins survive.
        if let pins = incoming[CommandHistory.projectKey] as? String {
            let kept = pins.components(separatedBy: ",").filter { $0 != EditorCommand.retiredPracticeID }
            incoming[CommandHistory.projectKey] = kept.isEmpty ? nil : kept.joined(separator: ",")
        }
        // A bookmark is a local capability. Never export it or trust bookmark
        // bytes supplied by another editor in a project file.
        for key in Self.folders {
            let id = (incoming.removeValue(forKey: key) as? String).flatMap(UUID.init(uuidString:))
            if let id {
                references[key] = id
                incoming[key] = local.data(forKey: "projectFolder." + id.uuidString) ?? Data()
            }
        }
        effects.read(&incoming)
        incoming = incoming.filter { schema.accepts($0.key, value: $0.value) }
        defaults.setPersistentDomain(incoming, forName: domain.name)
        last = values as NSDictionary
        loading = false
    }

    private func publish(force: Bool = false, restoring: Set<String> = []) {
        guard !loading else { return }
        var raw = defaults.persistentDomain(forName: domain.name) ?? [:]
        let converted = extractProfiles(&raw, migrating: false)
        if captureDependencies(in: &raw) || converted {
            loading = true
            defaults.setPersistentDomain(raw, forName: domain.name)
            loading = false
        }
        var saved = raw.filter { schema.accepts($0.key, value: $0.value) }
        guard force || !last.isEqual(to: saved) else { return }
        for key in Self.folders {
            if let bookmark = saved[key] as? Data {
                if !restoring.contains(key), bookmark != last[key] as? Data || references[key] == nil {
                    let id = UUID()
                    local.set(bookmark, forKey: "projectFolder." + id.uuidString)
                    references[key] = id
                }
            } else if last[key] != nil { references[key] = nil }
        }
        last = saved as NSDictionary
        for (key, reference) in references { saved[key] = reference.uuidString }
        effects.attach(to: &saved)
        if saved.isEmpty { changed?(nil) }
        else if let data = try? PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0) {
            changed?(data)
        }
    }
}
