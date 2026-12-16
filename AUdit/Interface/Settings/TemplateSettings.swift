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
    @State private var choices = TemplateChoices()
    @State private var review: TemplateReview?
    @State private var choosing = false
    private var library: [ProjectTemplate]? {
        _ = data
        return try? DocumentDefaults.templates(in: libraryDefaults)
    }
    // Creating a template is an explicit addition to the reusable library.
    // The source comes from the owner. The startup choice stays unchanged.
    private var libraryDefaults: UserDefaults { navigation?.project?.local ?? defaults }

    private var session: TimelineSession? {
        if let navigation, navigation.project != nil {
            guard let owner = navigation.owner, owner.editingAvailable, navigation.ownerWindow != nil else { return nil }
            return owner
        }
        let doc = ApplicationActions.lastEditorWindow?.windowController?.document ?? ApplicationActions.current
        let timeline = (doc as? TimelineDocument)?.session ?? (doc as? SoundDocument)?.timelineSession
        return timeline?.editingAvailable == true ? timeline : nil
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
                HStack {
                    Button("Template Options…") { choosing = true }
                        .accessibilityIdentifier("templates.options")
                    Text(choices.standard ? "Setup only" : "\(choices.panes.count) settings sections")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Save Current Project as Template") { prepare() }
                        .disabled(library == nil || session == nil || title.isEmpty)
                }
                if templates.contains(where: { $0.name == title }) {
                    Text("Review the changes before replacing this template.").font(.callout)
                }
                Text("Templates keep track order, folders, routing, levels and effects. Tracks start empty and unarmed.")
                    .font(.callout).foregroundStyle(.secondary)
                if let error { Text(error) }
            }
            TrackDefaultsSettings()
            TimelineBrowserSettings()
        }.formStyle(.grouped)
        .sheet(isPresented: $choosing) {
            TemplateOptions(initial: choices) { choices = $0 }
        }
        .sheet(item: $review) { item in
            TemplateReviewSheet(review: item) { save(item) }
        }
    }

    private func prepare() {
        guard let session, !title.isEmpty else { return }
        do {
            let existing = try DocumentDefaults.templates(in: libraryDefaults).first { $0.name == title }
            let item = try choices.capture(session, name: title)
            let pending = TemplateReview(item: item, previous: existing, session: session, defaults: libraryDefaults)
            if existing == nil && choices.standard { save(pending) }
            else { review = pending }
        } catch { self.error = error.localizedDescription }
    }

    private func save(_ pending: TemplateReview) {
        defer { review = nil }
        guard session?.revision == pending.sourceRevision,
              libraryDefaults.data(forKey: "projectTemplates") == pending.library else {
            error = "The project or template library changed. Review the template again."
            return
        }
        do {
            let current = try DocumentDefaults.templates(in: libraryDefaults)
            var next = current.filter { $0.name != pending.item.name }
            next.append(pending.item)
            try store(next.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
            if navigation?.project == nil && !pending.replacing { selected = pending.item.name }
            choices = TemplateChoices()
            name = ""
        } catch { self.error = error.localizedDescription }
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
