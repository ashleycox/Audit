import CoreAudio
import Foundation

/// Projects store the role's ID, label, direction and required channel count.
/// The hardware identifier, first physical channel and live-output confirmation
/// are saved only on this Mac, outside the project and settings transfers.
struct EquipmentRole: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case input = "Input"
        case playback = "Playback"
        case monitor = "Input monitoring"
    }

    let id: UUID
    var name: String
    var kind: Kind
    var channels: Int

    static let libraryKey = "equipmentRoles.v1"
    static let localKey = "deviceBindings.v1"

    struct Binding: Codable, Equatable, Sendable {
        let uid: String
        let first: Int
    }

    struct Bindings: Codable, Sendable {
        var routes: [UUID: Binding] = [:]
        var verifiedMonitor: Binding?
    }

    static func library(_ defaults: UserDefaults) -> [Self] {
        guard let data = defaults.data(forKey: libraryKey),
              let roles = try? JSONDecoder().decode([Self].self, from: data),
              Set(roles.map(\.id)).count == roles.count else { return [] }
        return roles.filter { !$0.name.isEmpty && ($0.channels == 2 || ($0.kind == .input && $0.channels == 1)) }
    }

    static func bindings(_ defaults: UserDefaults) -> Bindings {
        guard let data = defaults.data(forKey: localKey),
              let choices = try? JSONDecoder().decode(Bindings.self, from: data) else { return Bindings() }
        return choices
    }

    static func inputChoices(_ defaults: UserDefaults) -> [InputChoice] {
        library(defaults).filter { $0.kind == .input }.map {
            InputChoice(id: .role($0.id), name: "Role · " + $0.name, channels: $0.channels)
        }
    }

    static func resolved(_ route: RecordingRoute, defaults: UserDefaults) throws -> RecordingRoute {
        guard case .role(let id) = route.source else { return route }
        guard let role = library(defaults).first(where: { $0.id == id && $0.kind == .input }) else {
            throw TimelineFailure.invalid("The saved input role is missing. Choose an input in Track Settings.")
        }
        guard let binding = bindings(defaults).routes[id], !binding.uid.isEmpty,
              (0...255).contains(binding.first), (1...role.channels).contains(route.channels),
              (0...(role.channels - route.channels)).contains(route.firstChannel) else {
            throw TimelineFailure.invalid("Map “\(role.name)” to an input on this Mac in Audio Devices & Monitoring.")
        }
        return RecordingRoute(source: .device(binding.uid), firstChannel: binding.first + route.firstChannel, channels: route.channels)
    }

    /// A check never substitutes a microphone. With the optional skip policy
    /// an unavailable track stays untouched and is named in the recording log.
    static func inputs(_ requested: [ArmedInput], defaults: UserDefaults, available: [InputChoice],
                       maySkip: Bool) throws -> (connected: [ArmedInput], omitted: [String]) {
        var connected: [ArmedInput] = []
        var omitted: [String] = []
        for item in requested {
            let name = item.name ?? "Recording input"
            do {
                var confirmed = item
                confirmed.route = try resolved(item.route, defaults: defaults)
                let route = confirmed.route
                guard let device = available.first(where: { $0.id == route.source }),
                      route.channels > 0, route.channels <= device.channels, route.firstChannel >= 0,
                      route.firstChannel <= device.channels - route.channels else {
                    throw TimelineFailure.invalid("“\(name)” has no connected input with the selected channels.")
                }
                connected.append(confirmed)
            } catch {
                guard maySkip else { throw error }
                omitted.append(name)
            }
        }
        guard !connected.isEmpty else { throw TimelineFailure.invalid("None of the armed tracks has an available input.") }
        return (connected, omitted)
    }
}

extension CaptureSource {
    var isHardware: Bool {
        switch self {
        case .device, .role: true
        case .application, .system: false
        }
    }
}

extension TimelineProject {
    /// Input assignments belong to the project. Permission to record a live
    /// source belongs to the current editing session.
    func disarmingInputs() -> Self {
        var copy = self
        for index in copy.tracks.indices { copy.tracks[index].armed = false }
        return copy
    }
}
