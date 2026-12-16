import SwiftUI

/// Input channel assignments are setup data. Permission to record, the
/// scheduled start, and armed state never belong to the reusable setup.
struct TemplateChoices {
    var inputs = true
    var monitoring = false
    var colours = false
    var panes: Set<SettingsPane> = []
    var standard: Bool { inputs && !monitoring && !colours && panes.isEmpty }

    @MainActor func capture(_ session: TimelineSession, name: String) throws -> ProjectTemplate {
        var payload: Data?
        if !panes.isEmpty {
            let data: Data
            if let preferences = session.preferences {
                data = try ProjectSettingTransfer.capture(preferences, panes: panes, includeInherited: true)
            } else {
                data = try ProjectSettingTransfer.capture(defaults: session.defaults, panes: panes)
            }
            payload = try ProjectSettingTransfer.projectPayload(data, panes: panes)
        }
        let template = ProjectTemplate(name: name, project: session.project, settings: payload,
                                       sections: panes.map(\.rawValue).sorted(), colours: colours,
                                       monitoring: monitoring, inputs: inputs)
        try template.project.validate()
        return template
    }
}

@MainActor struct TemplateReview: Identifiable {
    let id = UUID()
    let item: ProjectTemplate
    let replacing: Bool
    let sourceRevision: UUID
    let library: Data?
    let changes: [String]
    let requirements: [String]

    init(item: ProjectTemplate, previous: ProjectTemplate?, session: TimelineSession, defaults: UserDefaults) {
        self.item = item
        replacing = previous != nil
        sourceRevision = session.revision
        library = defaults.data(forKey: "projectTemplates")
        var changes = [String]()
        let old = previous?.project, new = item.project
        func compare(_ name: String, _ before: String?, _ after: String) {
            if let before {
                if before != after { changes.append("\(name) · \(before) → \(after)") }
            } else { changes.append("\(name) · \(after)") }
        }
        compare("Rate", old.map { "\($0.sampleRate.formatted()) Hz" }, "\(new.sampleRate.formatted()) Hz")
        compare("Tracks", old.map { $0.tracks.count.formatted() }, new.tracks.count.formatted())
        compare("Folders", old.map { $0.folders.map(\.name).joined(separator: ", ") },
                new.folders.map(\.name).joined(separator: ", "))
        func inserts(_ items: [PluginInsert]) -> String {
            items.map { $0.descriptor.name + ($0.bypassed ? " (bypassed)" : "") }.joined(separator: ", ")
        }
        compare("Master gain", old.map { "\($0.masterGainDB.formatted()) dB" }, "\(new.masterGainDB.formatted()) dB")
        compare("Master inserts", old.map { inserts($0.masterInserts) }, inserts(new.masterInserts))
        if let old, old.masterInserts != new.masterInserts, inserts(old.masterInserts) == inserts(new.masterInserts) {
            changes.append("Master insert settings changed")
        }
        func describe(_ track: TimelineTrack) -> String {
            var details = [track.name, track.format?.rawValue ?? "Source channels", "\(track.gainDB.formatted()) dB",
                           "pan \(track.pan.formatted(.percent))", "depth \(track.depth.formatted(.percent))"]
            if let colour = track.colour { details.append(colour) }
            if track.muted { details.append("muted") }
            if track.solo { details.append("solo") }
            if track.locked { details.append("locked") }
            if track.monitorsInput { details.append("monitoring") }
            if !track.inserts.isEmpty { details.append(inserts(track.inserts)) }
            return details.joined(separator: ", ")
        }
        for i in new.tracks.indices {
            let track = new.tracks[i]
            let prior = old.flatMap { $0.tracks.indices.contains(i) ? $0.tracks[i] : nil }
            compare("Track \(i + 1)", prior.map(describe), describe(track))
            if let prior {
                if prior.input != track.input || prior.automation != track.automation { changes.append("\(track.name) routing changed") }
                if prior.folderID != track.folderID || prior.editGroup != track.editGroup { changes.append("\(track.name) group changed") }
                if prior.height != track.height || prior.automationInterpolation != track.automationInterpolation {
                    changes.append("\(track.name) track height or interpolation changed")
                }
                if prior.inserts != track.inserts && inserts(prior.inserts) == inserts(track.inserts) {
                    changes.append("\(track.name) insert settings changed")
                }
            }
        }
        if let old, old.tracks.count > new.tracks.count {
            for track in old.tracks.dropFirst(new.tracks.count) { changes.append("Remove \(track.name)") }
        }
        func values(_ data: Data?) -> [String: NSObject] {
            guard let data else { return [:] }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: NSObject]) ?? [:]
        }
        let prior = values(previous?.settings), incoming = values(item.settings)
        let entries = Dictionary(SettingEntry.catalogue(in: defaults).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for key in Set(prior.keys).union(incoming.keys).sorted() where prior[key] != incoming[key] {
            // The enabled checks are a Set. A second encoding can use
            // a different order while describing the very same recipe.
            if key == SavedAnalysisRecipe.key,
               SavedAnalysisRecipe.decode(prior[key] as? Data) == SavedAnalysisRecipe.decode(incoming[key] as? Data) {
                continue
            }
            let entry = entries[key]
            let label = entry?.label ?? key
            // Encoded recipes are opaque. Describe the changed recipe by
            // name, and show scalar differences in the Settings vocabulary.
            let values = [prior[key], incoming[key]].compactMap { value -> String? in
                guard let value, value is NSNumber || value is String else { return nil }
                return entry?.display(value)
            }.filter { !$0.isEmpty }
            let verb = prior[key] == nil ? "Include" : incoming[key] == nil ? "Remove" : "Change"
            changes.append((["\(verb) · \(label)"] + values).joined(separator: " → "))
        }
        self.changes = changes.filter { !$0.hasSuffix("· ") }
        var requirements = [String]()
        for track in new.tracks {
            guard let route = track.input else { continue }
            let source = session.availableInputs.first { $0.id == route.source }?.name ?? "Input to check"
            let monitoring = track.monitorsInput ? " · monitoring requested" : ""
            requirements.append("\(track.name) · \(source), channel \(route.firstChannel + 1), \(route.channels) channels\(monitoring)")
        }
        requirements += new.pluginDescriptors.map {
            $0.name + " · " + $0.formatName + (session.unavailablePlugins.contains($0) ? " unavailable" : "")
        }.sorted()
        self.requirements = requirements
    }
}

struct TemplateReviewSheet: View {
    static let title = "Review Template"
    let review: TemplateReview
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(review.item.name).font(.title3.bold())
            Text("Every track will be empty and unarmed. Check input assignments before recording.")
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if !review.requirements.isEmpty {
                        Text("Inputs and plug-ins").font(.headline)
                        lines(review.requirements)
                        Divider()
                    }
                    Text(review.replacing ? "Changes to the saved template" : "Template contents").font(.headline)
                    if review.changes.isEmpty { Text("No changes") }
                    lines(review.changes)
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("template.cancel")
                Button(review.replacing ? "Replace Template" : "Save Template") { confirm() }
                    .accessibilityIdentifier("template.confirm")
                    .disabled(review.replacing && review.changes.isEmpty)
            }
        }
        .padding(20).frame(width: 506, height: 402)
        .shortcutScope(Self.title)
    }
    private func lines(_ lines: [String]) -> some View {
        ForEach(lines.indices, id: \.self) { i in Text(lines[i]).fixedSize(horizontal: false, vertical: true) }
    }
}

struct TemplateOptions: View {
    static let title = "Template Options"
    @State private var choices: TemplateChoices
    @Environment(\.dismiss) private var dismiss
    let confirm: (TemplateChoices) -> Void

    init(initial: TemplateChoices, confirm: @escaping (TemplateChoices) -> Void) {
        _choices = State(initialValue: initial)
        self.confirm = confirm
    }

    private static var sections: [SettingsPane] { SettingsPane.allCases.filter { $0 != .shortcuts } }
    static var targets: Set<ShortcutTarget> {
        var buttons = ["template.inputs": "Keep input assignments", "template.monitoring": "Keep monitoring choices",
                       "template.colours": "Keep track colours", "template.cancel": "Cancel", "template.done": "Done",
                       "template.setup": "Setup Only"]
        for pane in sections { buttons["template." + pane.rawValue] = pane.title }
        var targets = TrackShortcutCatalogue.controls(title, buttons)
        targets.formUnion(TrackShortcutCatalogue.controls(TemplateReviewSheet.title, ["template.cancel": "Cancel",
                                                                                       "template.confirm": "Save or Replace Template"]))
        for scope in ["AUdit Settings", "Project Settings"] {
            targets.formUnion(TrackShortcutCatalogue.controls(scope, [
                "templates.options": "Template Options", "Save Current Project as Template": "Save Current Project as Template"
            ]))
        }
        return targets
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.title).font(.headline)
            Toggle("Keep input assignments", isOn: $choices.inputs)
                .accessibilityIdentifier("template.inputs")
                .onChange(of: choices.inputs) { if !choices.inputs { choices.monitoring = false } }
            Toggle("Keep monitoring choices", isOn: $choices.monitoring)
                .accessibilityIdentifier("template.monitoring")
                .disabled(!choices.inputs)
            Toggle("Keep track colours", isOn: $choices.colours).accessibilityIdentifier("template.colours")
            Text("No track starts armed. If an input is missing, choose another in Track Settings.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            Divider()
            Text("Include settings from this project").font(.headline)
            Text("Checked sections include inherited values. Device access, folder permissions, scheduled recordings and keyboard shortcuts stay on this Mac.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                    ForEach(Self.sections) { pane in
                        Toggle(pane.title, isOn: Binding(get: { choices.panes.contains(pane) }, set: { value in
                            if value { choices.panes.insert(pane) }
                            else { choices.panes.remove(pane) }
                        }))
                        .accessibilityIdentifier("template." + pane.rawValue)
                    }
                }.padding(3)
            }
            HStack {
                Button("Setup Only") { choices = TemplateChoices() }.accessibilityIdentifier("template.setup")
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("template.cancel")
                Button("Done") { confirm(choices); dismiss() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("template.done")
            }
        }
        .padding(20).frame(width: 492, height: 526)
        .shortcutScope(Self.title)
    }
}
