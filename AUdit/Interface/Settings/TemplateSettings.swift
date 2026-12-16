import SwiftUI

struct TemplateSettings: View {
    let defaults: UserDefaults
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @AppStorage("newSoundRate") private var soundRate = 44_100
    @AppStorage("newSoundChannels") private var channels = 1
    @AppStorage("newProjectRate") private var projectRate = 48_000
    @AppStorage("newProjectTemplate") private var selected = ""
    @AppStorage("projectTemplates") private var data: Data?
    @State private var name = ""
    @State private var error: String?
    private var library: [ProjectTemplate]? {
        _ = data
        return try? DocumentDefaults.templates(in: libraryDefaults)
    }
    // Creating a template is an explicit addition to the reusable library.
    // The source comes from the owner. The startup choice stays unchanged.
    private var libraryDefaults: UserDefaults { navigation?.project?.local ?? defaults }

    private var project: TimelineProject? {
        if let navigation, navigation.project != nil {
            guard let owner = navigation.owner, owner.editingAvailable, navigation.ownerWindow != nil else { return nil }
            return owner.project
        }
        let doc = ApplicationActions.lastEditorWindow?.windowController?.document ?? ApplicationActions.current
        let timeline = (doc as? TimelineDocument)?.session ?? (doc as? SoundDocument)?.timelineSession
        return timeline?.editingAvailable == true ? timeline?.project : nil
    }
    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let library = self.library
        let templates = library ?? []
        return Form {
            SharedSetting("New sounds", pane: .templates, key: "newSoundRate") {
                Section("New sounds") {
                    ratePicker("Sound sample rate", value: $soundRate).accessibilityIdentifier("newSoundRate")
                    Stepper("Channels: \(channels)", value: $channels, in: 1...32)
                        .accessibilityIdentifier("newSoundChannels")
                }
            }
            Section("New projects") {
                if library == nil { Text("The saved template library could not be read.") }
                SharedSetting("Starting template and sample rate", pane: .templates, key: "newProjectTemplate") {
                    Picker("Starting template", selection: $selected) {
                        Text("Empty project").tag("")
                        ForEach(templates) { Text($0.name).tag($0.name) }
                    }
                    .accessibilityIdentifier("newProjectTemplate")
                    if selected.isEmpty { ratePicker("Project sample rate", value: $projectRate).accessibilityIdentifier("newProjectRate") }
                    else if let template = templates.first(where: { $0.name == selected }) {
                        LabeledContent("Template format", value: "\(Int(template.sampleRate)) Hz, \(template.tracks.count) tracks")
                        Button("Remove Selected Template") {
                            do {
                                let current = try DocumentDefaults.templates(in: libraryDefaults)
                                try store(current.filter { $0.name != selected })
                                selected = ""
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                }
                TextField("Template name", text: $name).accessibilityLabel("Template name").accessibilityIdentifier("templates.name")
                Button("Save Current Project as Template") {
                    guard let project else { return }
                    do {
                        let current = try DocumentDefaults.templates(in: libraryDefaults)
                        // Template names are the selection keys. Reject duplicates so the
                        // default remains unambiguous.
                        guard !current.contains(where: { $0.name == title }) else { return }
                        let item = ProjectTemplate(name: title, project: project)
                        try item.project.validate()
                        try store((current + [item]).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
                        if navigation?.project == nil { selected = title }
                        name = ""
                    } catch { self.error = error.localizedDescription }
                }.disabled(library == nil || project == nil || title.isEmpty || templates.contains { $0.name == title })
                Text("Templates keep track order, folders, routing, mix settings and effects. Each new project starts with empty tracks.")
                    .foregroundStyle(.secondary)
                if let error { Text(error) }
            }
            TrackDefaultsSettings()
            TimelineBrowserSettings()
        }.formStyle(.grouped)
    }

    private func ratePicker(_ title: String, value: Binding<Int>) -> some View {
        Picker(title, selection: value) {
            ForEach(DocumentDefaults.rates, id: \.self) { Text("\($0) Hz").tag($0) }
        }
    }
    private func store(_ items: [ProjectTemplate]) throws {
        libraryDefaults.set(try JSONEncoder().encode(items), forKey: "projectTemplates")
        error = nil
    }
}
