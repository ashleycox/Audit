import AppKit
import SwiftUI

/// Session history can contain cut audio. Keep deletion separate from
/// preferences and never offer a rack's only dry source as disposable data.
struct SavedSessionsView: View {
    @Environment(\.dismiss) private var dismiss
    let sessions: URL
    let racks: URL
    @State private var items: [WaveformSession.StoredItem]

    init(sessions: URL = WaveformSession.folder, racks: URL = WaveformSession.rackFolder,
         inventory: [WaveformSession.StoredItem] = []) {
        self.sessions = sessions
        self.racks = racks
        _items = State(initialValue: inventory)
    }
    @State private var selection: Set<URL> = []
    @State private var busy = false
    @State private var error: String?
    @State private var confirm = false

    private var selected: [WaveformSession.StoredItem] {
        items.filter { $0.protection == nil && selection.contains($0.id) }
    }

    private var openFiles: [URL] {
        NSDocumentController.shared.documents.compactMap(\.fileURL)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Saved Sessions on This Mac").font(.title2.bold())
            Text("Sessions include view settings, pending edits and undo history. Moving them to the Trash leaves your recordings and rack originals in place.")
                .fixedSize(horizontal: false, vertical: true)
            List(items) { item in
                HStack {
                    Group {
                        if item.protection != nil {
                            Label(item.name, systemImage: "lock")
                        } else {
                            Toggle(item.name, isOn: Binding(get: { selection.contains(item.id) }, set: { enabled in
                                if enabled { selection.insert(item.id) } else { selection.remove(item.id) }
                            }))
                            .accessibilityIdentifier("session.select." + item.id.lastPathComponent)
                        }
                    }.lineLimit(2).truncationMode(.middle)
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text(item.protection ?? (item.steps == 1 ? "1 undo step" : "\(item.steps) undo steps"))
                        Text(item.modified, format: .dateTime.day().month().year().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(item.bytes, format: .byteCount(style: .file)).monospacedDigit().frame(minWidth: 90, alignment: .trailing)
                }
                .accessibilityElement(children: .contain)
            }
            .accessibilityLabel("Sessions and protected originals")
            .overlay {
                if busy { ProgressView("Reading saved sessions…") }
                else if items.isEmpty { ContentUnavailableView("No saved sessions", systemImage: "clock") }
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button("Refresh") { Task { await reload() } }
                Spacer()
                let bytes = selected.reduce(Int64.zero) { $0 + $1.bytes }
                if selected.isEmpty { Text("No sessions selected").foregroundStyle(.secondary) }
                else { Text("\(selected.count) selected · \(bytes.formatted(.byteCount(style: .file)))") }
                Button("Move to Trash…", role: .destructive) { confirm = true }.disabled(selected.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18).frame(minWidth: 580, minHeight: 380)
        .disabled(busy)
        .confirmationDialog("Move the selected sessions to the Trash?", isPresented: $confirm) {
            Button("Move to Trash", role: .destructive) {
                let pending = selected
                Task { await reload(removing: pending) }
            }
        } message: {
            Text(selected.map(\.name).joined(separator: "\n"))
        }
        .task { if items.isEmpty { await reload() } }
        .shortcutScope("Saved Sessions")
    }

    private func reload(removing pending: [WaveformSession.StoredItem] = []) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        selection = []
        if !pending.isEmpty {
            do { try await WaveformSession.discard(pending, open: openFiles, sessions: sessions) }
            catch { self.error = error.localizedDescription }
        }
        do { items = try await WaveformSession.inventory(open: openFiles, sessions: sessions, racks: racks) }
        catch { items = []; self.error = error.localizedDescription }
    }
}
