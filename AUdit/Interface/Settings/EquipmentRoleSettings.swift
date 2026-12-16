import SwiftUI

/// Role definitions travel with the project. The hardware mapping picker always
/// writes to the application's local store, even inside Project Settings.
struct EquipmentRoleSettings: View {
    let defaults: UserDefaults
    let outputs: [OutputDevice]
    @Binding var revision: UUID
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @AppStorage(EquipmentRole.libraryKey) private var data: Data?
    @State private var selected: UUID?
    @State private var name = ""
    @State private var direction = EquipmentRole.Kind.input
    @State private var stereo = false
    @State private var inputs: [InputChoice] = []
    @State private var expanded = false

    private var local: UserDefaults { navigation?.project?.local ?? defaults }
    private var roles: [EquipmentRole] { _ = data; return EquipmentRole.library(defaults) }
    private var role: EquipmentRole? { roles.first { $0.id == selected } }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var allowed: Bool {
        !trimmed.isEmpty && !roles.contains { $0.id != selected && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
    }

    var body: some View {
        Section {
            DisclosureGroup("Equipment roles", isExpanded: $expanded) {
                Picker("Role", selection: $selected) {
                    Text("New role").tag(UUID?.none)
                    ForEach(roles) { Text($0.name + " · " + $0.kind.rawValue).tag(Optional($0.id)) }
                }.accessibilityIdentifier(EquipmentRole.libraryKey)
                TextField("Role name", text: $name, prompt: Text("Studio headphones"))
                    .accessibilityIdentifier("equipment.name")
                if role == nil {
                    Picker("Use for", selection: $direction) {
                        ForEach(EquipmentRole.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.accessibilityIdentifier("equipment.direction")
                    if direction == .input {
                        Toggle("Stereo input", isOn: $stereo).accessibilityIdentifier("equipment.stereo")
                    }
                }
                HStack {
                    Button(role == nil ? "Add Role" : "Rename Role") { save() }
                        .disabled(!allowed || trimmed == role?.name).accessibilityIdentifier("equipment.save")
                    if let role {
                        Button("Remove Role") {
                            data = try? JSONEncoder().encode(roles.filter { $0.id != role.id })
                            selected = nil
                            revision = UUID()
                        }.accessibilityIdentifier("equipment.remove")
                    }
                }
                if let role { mapping(role) }
                Text("Choose a role for playback, input monitoring or a track. The project saves the role and channel count. Each Mac keeps its own device and channels.")
                    .foregroundStyle(.secondary).font(.callout)
            }
            .accessibilityIdentifier("equipment.expand")
            .onChange(of: selected) { name = role?.name ?? "" }
            .task(id: revision) {
                inputs = (try? await Task.detached { try CaptureHardware.sources().filter { $0.id.isHardware } }.value) ?? []
            }
            .onSettingsReveal { key in
                if key == EquipmentRole.libraryKey || key == EquipmentRole.localKey { expanded = true }
            }
        }
    }

    private func save() {
        let edited = role ?? EquipmentRole(id: UUID(), name: trimmed, kind: direction, channels: direction == .input && !stereo ? 1 : 2)
        var updated = roles
        if let index = updated.firstIndex(where: { $0.id == edited.id }) { updated[index].name = trimmed }
        else { updated.append(edited) }
        data = try? JSONEncoder().encode(updated)
        selected = edited.id
        revision = UUID()
    }

    private struct Choice: Identifiable {
        let id: String
        let name: String
        let channels: Int
    }

    private func choices(_ role: EquipmentRole) -> [Choice] {
        if role.kind == .input {
            return inputs.compactMap {
                guard case .device(let uid) = $0.id, $0.channels >= role.channels else { return nil }
                return Choice(id: uid, name: $0.name, channels: $0.channels)
            }
        }
        return outputs.filter { $0.channels >= role.channels }.map { Choice(id: $0.id, name: $0.name, channels: $0.channels) }
    }

    @ViewBuilder private func mapping(_ role: EquipmentRole) -> some View {
        let choices = choices(role)
        let binding = EquipmentRole.bindings(local).routes[role.id]
        let device = choices.first { $0.id == binding?.uid }
        Picker("Device on this Mac", selection: Binding(get: { binding?.uid ?? "" }, set: { uid in
            bind(uid.isEmpty ? nil : .init(uid: uid, first: 0), to: role.id)
        })) {
            Text("Not mapped").tag("")
            if let binding, device == nil { Text("Disconnected device").tag(binding.uid) }
            ForEach(choices) { Text($0.name).tag($0.id) }
        }
        .accessibilityIdentifier(EquipmentRole.localKey)
        if let binding, let device {
            let limit = device.channels - role.channels
            Picker(role.channels == 1 ? "Input channel" : "Channel pair", selection: Binding(get: { binding.first }, set: {
                bind(.init(uid: device.id, first: $0), to: role.id)
            })) {
                if !(0...limit).contains(binding.first) { Text("Unavailable channels").tag(binding.first) }
                ForEach(0...limit, id: \.self) { index in
                    Text(role.channels == 1 ? "\(index + 1)" : "\(index + 1) and \(index + 2)").tag(index)
                }
            }.accessibilityIdentifier("equipment.channels")
        }
    }

    private func bind(_ value: EquipmentRole.Binding?, to id: UUID) {
        var choices = EquipmentRole.bindings(local)
        choices.routes[id] = value
        if let encoded = try? JSONEncoder().encode(choices) { local.set(encoded, forKey: EquipmentRole.localKey) }
        revision = UUID()
    }
}
