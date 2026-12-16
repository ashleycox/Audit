import Foundation

struct QuickRecordingPreset: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var route: RecordingRoute
    var rate: Int
    var suggestion: Suggestion?

    /// A one-off take has no saved settings. Use mono for one input and
    /// the first pair for a stereo or multichannel device. Keep the device
    /// rate so an immediate take does not request a clock change.
    static func immediate(input: InputChoice) throws -> Self {
        let route = RecordingRoute(source: input.id, firstChannel: 0, channels: min(2, input.channels))
        guard case .device = input.id, route.validConfiguration,
              let value = input.rate, let rate = Int(exactly: value), DocumentDefaults.rates.contains(rate) else {
            throw TimelineFailure.invalid("The Mac’s input has no usable channels or sample rate. Choose a device and rate in Recording Presets.")
        }
        return Self(name: "Quick Recording", route: route, rate: rate)
    }

    /// Intentionally incapable of representing dates, armed state or stop
    /// limits. The window has to load a suggestion before it can take effect.
    struct Suggestion: Codable, Equatable, Sendable {
        var trigger: CapturePlan.Trigger
        var thresholdDB: Double
        var historySeconds: Double

        var plan: CapturePlan {
            CapturePlan(trigger: trigger, thresholdDB: thresholdDB, historySeconds: historySeconds)
        }
    }

    init(id: UUID = UUID(), name: String, route: RecordingRoute, rate: Int, suggestion: Suggestion? = nil) {
        self.id = id
        self.name = name
        self.route = route
        self.rate = rate
        self.suggestion = suggestion
    }
}

@MainActor struct QuickRecordingPresets {
    static let menuBarKey = "showRecordingInMenuBar"
    static let libraryKey = "quickRecordingPresets.v1"

    var entries: [QuickRecordingPreset] = []
    var defaultID: UUID?
    var defaultPreset: QuickRecordingPreset? { entries.first { $0.id == defaultID } }

    private struct Library: Codable {
        var entries: [QuickRecordingPreset]
        var defaultID: UUID?
    }

    /// A preset saved in a project must satisfy the same validation as a
    /// newly saved preset. Never accept an automatically armed capture plan.
    static func valid(_ data: Data) -> Bool {
        guard let library = try? JSONDecoder().decode(Library.self, from: data) else { return false }
        let ids = Set(library.entries.map(\.id))
        guard ids.count == library.entries.count, library.defaultID.map(ids.contains) != false else { return false }
        return library.entries.allSatisfy { preset in
            !preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && DocumentDefaults.rates.contains(preset.rate)
                && preset.route.validConfiguration
                && (preset.suggestion == nil || (try? preset.suggestion?.plan.validate()) != nil)
        }
    }

    init(in defaults: UserDefaults) {
        guard let data = defaults.data(forKey: Self.libraryKey),
              let library = try? JSONDecoder().decode(Library.self, from: data) else { return }
        entries = library.entries
        defaultID = entries.contains { $0.id == library.defaultID } ? library.defaultID : entries.first?.id
    }

    mutating func save(_ draft: QuickRecordingPreset, editing: Bool, in defaults: UserDefaults) throws {
        var preset = draft
        preset.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !preset.name.isEmpty else { throw TimelineFailure.invalid("Enter a preset name.") }
        guard !entries.contains(where: { $0.id != preset.id && $0.name.localizedCaseInsensitiveCompare(preset.name) == .orderedSame }) else {
            throw TimelineFailure.invalid("A recording preset already has that name.")
        }
        guard DocumentDefaults.rates.contains(preset.rate), preset.route.validConfiguration else {
            throw TimelineFailure.invalid("Choose a recording input, channel range and sample rate.")
        }
        try preset.suggestion?.plan.validate()
        if editing {
            guard let index = entries.firstIndex(where: { $0.id == preset.id }) else {
                throw TimelineFailure.invalid("This preset has been deleted.")
            }
            entries[index] = preset
        } else {
            entries.append(preset)
            if defaultID == nil { defaultID = preset.id }
        }
        persist(in: defaults)
    }

    mutating func select(_ id: UUID, in defaults: UserDefaults) {
        guard entries.contains(where: { $0.id == id }) else { return }
        defaultID = id
        persist(in: defaults)
    }

    mutating func delete(_ id: UUID, in defaults: UserDefaults) {
        entries.removeAll { $0.id == id }
        // If the default is removed, choose the first remaining preset or leave the library with no
        // default when empty.
        if defaultID == id { defaultID = entries.first?.id }
        persist(in: defaults)
    }

    private func persist(in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(Library(entries: entries, defaultID: defaultID)), forKey: Self.libraryKey)
    }
}
