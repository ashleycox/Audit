import AppKit
import SwiftUI

struct VSTCatalogFolders: View {
    let result: ([PluginHealth.Record]) -> Void
    @State private var locations: [PluginFolders.Location] = []
    @State private var revision = UUID()
    @State private var scanning = false
    @State private var message: String?

    var body: some View {
        HStack {
            Button("Add VST3 Folder…") { choose() }
            if !locations.isEmpty {
                Menu("Folders") {
                    ForEach(locations) { entry in
                        Button("Remove " + entry.path + (entry.available ? "" : " (unavailable)")) {
                            Task { await PluginFolders.shared.remove(entry.id); revision = UUID() }
                        }
                    }
                }.fixedSize()
            }
            if scanning { ProgressView().controlSize(.small).accessibilityLabel("Scanning plug-ins") }
        }
        .task(id: revision) {
            scanning = true
            locations = await PluginFolders.shared.locations()
            do {
                let entries = try await PluginHealth.shared.scan()
                try Task.checkCancellation()
                result(entries)
                scanning = false
            } catch is CancellationError {} catch {
                message = error.localizedDescription
                scanning = false
            }
        }
        .alert("VST3 Folders", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    private func choose() {
        // Use the open panel to establish file access for a user-chosen plug-in location. The
        // stored catalogue bookmark lets later scans reopen it.
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Add Folder"
        panel.message = "Choose the folder containing your VST3 plug-ins."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do { try await PluginFolders.shared.add(url); revision = UUID() }
                catch { message = error.localizedDescription }
            }
        }
    }
}
