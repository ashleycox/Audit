import AppKit
import SwiftUI

struct VSTCatalogFolders: View {
    let result: ([PluginHealth.Record]) -> Void
    @State private var locations: [PluginFolders.Location] = []
    @State private var revision = UUID()
    @State private var scanning = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
            if let message {
                EffectDependencyWarning(text: message).font(.callout)
            }
        }
        .task(id: revision) {
            scanning = true
            message = nil
            defer {
                // A superseded scan must leave the next progress indicator alone.
                if !Task.isCancelled { scanning = false }
            }
            let current = await PluginFolders.shared.locations()
            guard !Task.isCancelled else { return }
            locations = current
            do {
                let entries = try await PluginHealth.shared.scan()
                try Task.checkCancellation()
                result(entries)
            } catch {
                if !Task.isCancelled && !(error is CancellationError) { message = error.localizedDescription }
            }
        }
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
                catch { if !Task.isCancelled && !(error is CancellationError) { message = error.localizedDescription } }
            }
        }
    }
}
