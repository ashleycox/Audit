import Foundation

struct QuickRecordingPreset: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var route: RecordingRoute
    var rate: Int

    init(id: UUID = UUID(), name: String, route: RecordingRoute, rate: Int) {
        self.id = id
        self.name = name
        self.route = route
        self.rate = rate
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
        guard DocumentDefaults.rates.contains(preset.rate), (1...2).contains(preset.route.channels),
              preset.route.firstChannel >= 0, preset.route.firstChannel <= Int.max - preset.route.channels else {
            throw TimelineFailure.invalid("Choose a recording input, channel range and sample rate.")
        }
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
