import Foundation

/// The same selection drives the draft sheet, the transport and capture.
/// Track IDs and resolved channels are the contract with the recorder. Names
/// are for display only, in project order, including collapsed folders.
struct ProjectRecordingPlan: Equatable, Sendable {
    private(set) var routes = [UUID: RecordingRoute]()
    private(set) var connected = [String]()
    private(set) var unavailable = [String]()
    private(set) var unassigned = [String]()
    private(set) var locked = [String]()
    private let maySkip: Bool

    init(tracks: [TimelineTrack], names: TrackNames, available: [InputChoice]?, defaults: UserDefaults, maySkip: Bool) {
        self.maySkip = maySkip
        for track in tracks where track.armed {
            let name = names[track]
            if track.locked { locked.append(name); continue }
            guard let input = track.input else { unassigned.append(name); continue }
            // A nil inventory is provisional. Count each assigned route so
            // a first scan cannot silently drop a track during startup.
            guard let route = try? EquipmentRole.resolved(input, defaults: defaults), route.validProjectConfiguration,
                  available?.contains(where: { route.isAvailable(in: $0) }) ?? true else {
                unavailable.append(name)
                continue
            }
            routes[track.id] = route
            connected.append(name)
        }
    }

    var canRecord: Bool {
        !connected.isEmpty && locked.isEmpty && unassigned.isEmpty && (unavailable.isEmpty || maySkip)
    }

    var skipsTracks: Bool { canRecord && !unavailable.isEmpty }
    var isEmpty: Bool { connected.isEmpty && unavailable.isEmpty && unassigned.isEmpty && locked.isEmpty }

    /// Quote complete names so an embedded comma or a repeated name
    /// qualified with its track number is still one destination.
    private func names(_ list: [String]) -> String {
        list.map { "“\($0)”" }.formatted(.list(type: .and))
    }

    var problem: String? {
        guard !canRecord, !isEmpty else { return nil }
        var reasons = [String]()
        if !locked.isEmpty { reasons.append("Unlock \(names(locked)) before recording.") }
        if !unassigned.isEmpty { reasons.append("Choose an input for \(names(unassigned)).") }
        if !unavailable.isEmpty { reasons.append("Reconnect or change the input for \(names(unavailable)).") }
        return reasons.joined(separator: " ")
    }

    var summary: String {
        if let problem { return problem }
        guard canRecord else { return "No tracks armed." }
        if skipsTracks { return "Will skip \(names(unavailable)). Will record \(names(connected))." }
        return "Will record \(names(connected))."
    }

    /// Long lists stay available in full in the recording path popover
    /// and as a VoiceOver value, without displacing the transport.
    var counts: String {
        if !canRecord {
            let count = unavailable.count + unassigned.count + locked.count
            return count == 1 ? "Check one armed input" : "Check \(count) armed inputs"
        }
        let ready = connected.count == 1 ? "1 track ready" : "\(connected.count) tracks ready"
        return skipsTracks ? "Will skip \(unavailable.count) · " + ready : ready
    }

    /// Resolve the requested roles again against a fresh hardware scan.
    /// A newly missing or reconnected input, or a role repointed to another
    /// microphone, must never change the take the editor just reviewed.
    func confirm(_ requested: [ArmedInput], defaults: UserDefaults, available: [InputChoice]) throws -> [ArmedInput] {
        guard canRecord else { throw TimelineFailure.invalid(summary) }
        let current = try? EquipmentRole.inputs(requested, defaults: defaults, available: available, maySkip: true)
        guard let current, current.connected.count == routes.count,
              current.connected.allSatisfy({ routes[$0.track] == $0.route }),
              current.omitted == unavailable,
              !skipsTracks || defaults.bool(forKey: "recordAvailableInputs") else {
            let actual = Dictionary((current?.connected ?? []).map { ($0.track, $0.route) }, uniquingKeysWith: { first, _ in first })
            let changes = requested.compactMap { item in
                actual[item.track] == routes[item.track] ? nil : item.displayName
            }
            throw ChangedInputs(available: available, tracks: changes.isEmpty ? unavailable : changes)
        }
        return current.connected
    }

    /// Return the very scan that failed to the controls so the next
    /// press can be deliberate even if Core Audio sent no notification.
    struct ChangedInputs: LocalizedError {
        let available: [InputChoice]
        var tracks: [String] = []
        var errorDescription: String? {
            let affected = tracks.isEmpty ? "" : " for " + tracks.formatted(.list(type: .and))
            return "The recording inputs changed" + affected + ". Check the armed tracks in Set Up Recording and try again."
        }
    }
}
