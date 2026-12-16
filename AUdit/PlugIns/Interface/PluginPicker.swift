import SwiftUI

struct PluginPicker: View {
    let select: (PluginDescriptor) -> Void
    let close: () -> Void
    @State private var records: [PluginHealth.Record] = []
    @State private var scanned = false
    private var catalog: [PluginDescriptor] { records.map(\.descriptor) }
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading) {
            TextField("Search audio effects", text: $query)
            List {
                Section("Built-in Effects") {
                    ForEach(PluginCatalog.builtInEffects.filter(matches)) { item in addButton(item) }
                }
                Section("Installed Plug-ins") {
                    ForEach(catalog.filter { item in
                        // The system scan also returns Apple's built-in units. Use component
                        // identity to omit duplicate rows while preserving distinct components with
                        // similar names.
                        matches(item) && !PluginCatalog.builtInEffects.contains { $0.id == item.id }
                    }) { item in addButton(item) }
                }
            }
            HStack {
                VSTCatalogFolders { entries in records = entries; scanned = true }
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
            }
        }.padding(16).frame(minWidth: 440, minHeight: 400).shortcutScope("Add Plug-in")
    }

    private func matches(_ item: PluginDescriptor) -> Bool {
        query.isEmpty || item.name.localizedCaseInsensitiveContains(query) || item.manufacturer.localizedCaseInsensitiveContains(query)
    }

    private func addButton(_ item: PluginDescriptor) -> some View {
        let state = records.first { $0.id == item.id }?.state
        let status = state == .enabled ? item.formatName : state?.rawValue ?? (scanned ? "Unavailable" : "Checking…")
        return Button {
            guard state == .enabled else { return }
            select(item)
        } label: {
            LabeledContent(item.name, value: status)
        }.buttonStyle(.plain).accessibilityIdentifier("plugInChain.add." + item.id)
            .disabled(state != .enabled)
            .helpTag(state == .enabled ? "Add this effect." : "Open Effects & Plug-ins settings to check availability or retry.")
    }
}
