import SwiftUI
import UniformTypeIdentifiers

/// Keep an immutable source while reviewing. A source window can close,
/// change its settings or change name while this sheet is open.
struct SettingsTransferView: View {
    static let scope = "Transfer Project Settings"
    let model: SettingsNavigation
    let project: ProjectPreferences
    @State private var source: Source?
    @State private var selected: Set<SettingsPane>
    @State private var replacing = false
    @State private var inherited = false
    @State private var busy = false
    @State private var problem: String?
    @State private var preview: ProjectSettingTransfer.Review?
    @State private var exportData: Data?
    @Environment(\.dismiss) private var dismiss

    private struct Source {
        let title: String
        let sections: Set<SettingsPane>
        let explicit: Data
        let resolved: Data?
    }

    init(model: SettingsNavigation, project: ProjectPreferences) {
        self.model = model
        self.project = project
        _selected = State(initialValue: [model.pane])
    }

    private var documents: [NSDocument] {
        NSDocumentController.shared.documents.filter { document in
            guard let other = document.activeTimeline?.preferences else { return false }
            return other !== project
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.scope).font(.title2.bold())
            HStack {
                Button("Export This Project") {
                    source = nil
                    inherited = false
                    refresh()
                }.accessibilityIdentifier("settingReview.export")
                Menu("Copy From Open Project") {
                    ForEach(documents, id: \.self) { document in
                        Button(document.displayName) { copy(document) }
                    }
                }.disabled(documents.isEmpty).accessibilityIdentifier("settingReview.copy")
                Button("Import File…") { chooseFile() }.accessibilityIdentifier("settingReview.import")
            }
            Text(source.map { "From " + $0.title } ?? "Export settings from this project")
                .font(.headline).lineLimit(2).truncationMode(.middle)
            if source != nil {
                Picker("Existing overrides", selection: $replacing) {
                    Text("Merge").tag(false)
                    Text("Replace in selected sections").tag(true)
                }.pickerStyle(.segmented).accessibilityIdentifier("settingReview.mode")
                Text(replacing ? "Remove other portable overrides in these sections." :
                        "Keep other overrides. Incoming values take precedence in conflicts.")
                    .foregroundStyle(.secondary)
            }
            if source == nil || source?.resolved != nil {
                Toggle("Include inherited values", isOn: $inherited)
                    .accessibilityIdentifier("settingReview.include")
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading) {
                    Text("Sections").font(.headline)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(model.panes) { pane in
                                Toggle(pane.title, isOn: Binding(
                                    get: { selected.contains(pane) },
                                    set: { if $0 { selected.insert(pane) } else { selected.remove(pane) } }
                                )).disabled(source?.sections.contains(pane) == false)
                                    .accessibilityIdentifier("settingReview.section." + pane.rawValue)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.frame(width: 230)
                Divider()
                VStack(alignment: .leading) {
                    Text(source == nil ? "Included settings" : "Changes to this project").font(.headline)
                    if let problem {
                        Text(problem).foregroundStyle(.red).textSelection(.enabled)
                    } else if let preview {
                        if selected.isEmpty { Text("Select at least one section.") }
                        else {
                            let count = preview.changes.count == 1 ? "1 setting" : "\(preview.changes.count) settings"
                            let conflicts = preview.conflicts == 1 ? "1 conflict" : "\(preview.conflicts) conflicts"
                            Text(source == nil ? count : count + " · " + conflicts)
                            ForEach(preview.missing, id: \.self) { Text($0).foregroundStyle(.red) }
                            List(preview.changes.indices, id: \.self) { i in
                                Text(source == nil ? preview.exported[i] : preview.changes[i]).fixedSize(horizontal: false, vertical: true)
                            }.listStyle(.bordered)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Keyboard shortcuts, device assignments, folder permissions and recent activity stay on this Mac.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("settingReview.cancel")
                Button(source == nil ? "Export…" : "Apply") { finish() }
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("settingReview.finish")
                    .disabled(preview?.changes.isEmpty != false || preview?.missing.isEmpty != true || problem != nil)
            }
        }
        .padding(20).frame(minWidth: 735, idealWidth: 760, minHeight: 540, idealHeight: 580)
        .disabled(busy).interactiveDismissDisabled(busy).shortcutScope(Self.scope)
        .onAppear { refresh() }
        .onChange(of: selected) { refresh() }
        .onChange(of: inherited) { refresh() }
        .onChange(of: replacing) { refresh() }
    }

    private func refresh() {
        problem = nil
        do {
            if let source {
                let data = inherited ? source.resolved ?? source.explicit : source.explicit
                preview = try ProjectSettingTransfer.review(data, for: project, panes: selected, replacing: replacing)
            } else {
                let data = try ProjectSettingTransfer.capture(project, panes: selected, includeInherited: inherited)
                exportData = data
                // An empty target shows every exported setting, including
                // explicit choices equal to the application value.
                preview = try ProjectSettingTransfer.review(data, for: ProjectPreferences(), panes: selected, replacing: false, exporting: true)
            }
        } catch { problem = error.localizedDescription }
    }

    private func copy(_ document: NSDocument) {
        guard let other = document.activeTimeline?.preferences else { return }
        do {
            let panes = Set(model.panes)
            source = try Source(title: document.displayName, sections: panes,
                                explicit: ProjectSettingTransfer.capture(other, panes: panes),
                                resolved: ProjectSettingTransfer.capture(other, panes: panes, includeInherited: true))
            inherited = false
            refresh()
        } catch { problem = error.localizedDescription }
    }

    private static var fileType: UTType { UTType(filenameExtension: "auditsettings") ?? .data }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.fileType]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let data = try await Self.read(url)
                let panes = try ProjectSettingTransfer.sections(in: data)
                source = Source(title: url.lastPathComponent, sections: panes, explicit: data, resolved: nil)
                selected = panes
                inherited = false
                refresh()
            } catch { problem = error.localizedDescription }
        }
    }

    private func finish() {
        do {
            if let source {
                let data = inherited ? source.resolved ?? source.explicit : source.explicit
                let current = try ProjectSettingTransfer.review(data, for: project, panes: selected, replacing: replacing)
                guard current.changes == preview?.changes, current.conflicts == preview?.conflicts else {
                    preview = current
                    return
                }
                try ProjectSettingTransfer.apply(data, to: project, panes: selected, replacing: replacing)
                model.refreshFormAfterReset()
                dismiss()
            } else if let exportData {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "Project.auditsettings"
                panel.allowedContentTypes = [Self.fileType]
                guard panel.runModal() == .OK, let url = panel.url else { return }
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        try await Self.write(exportData, to: url)
                        dismiss()
                    } catch { problem = error.localizedDescription }
                }
            }
        } catch { problem = error.localizedDescription }
    }

    @concurrent private static func read(_ url: URL) async throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: 16 * 1024 * 1024 + 1) ?? Data()
    }

    @concurrent private static func write(_ data: Data, to url: URL) async throws {
        try data.write(to: url, options: .atomic)
    }
}
