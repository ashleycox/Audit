import AppKit
import SwiftUI

struct RetentionPicker: View {
    let title: String
    let key: String
    @AppStorage private var days: Int

    init(_ title: String, key: String) {
        self.title = title
        self.key = key
        _days = AppStorage(wrappedValue: 0, key)
    }

    var body: some View {
        SharedSetting(title, pane: .storage, key: key) {
            Picker(title, selection: $days) {
                Text("Indefinitely").tag(0)
                ForEach([7, 30, 90, 365], id: \.self) { Text("\($0) days").tag($0) }
            }.accessibilityIdentifier(key)
        }
    }
}

struct StorageReportView: View {
    let defaults: UserDefaults
    var preview: LocalStorageReport?
    @Environment(\.dismiss) private var dismiss
    @State private var result: LocalStorageReport?
    @State private var refresh = UUID()
    @State private var scanning = false
    @State private var issue: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Local storage").font(.title2.bold())
            if let report = preview ?? result {
                List(report.groups) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(group.id, value: group.bytes.formatted(.byteCount(style: .file)))
                            .font(.headline).monospacedDigit()
                        Text(group.retention + (group.oldest.map { " · Oldest " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
                        Text(group.location).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }.accessibilityLabel("Storage by category")
                if let problem = report.issue { Text(problem) }
            }
            if scanning { ProgressView("Reading storage…") }
            if let issue { Text(issue) }
            Text("The waveform cache can be rebuilt from the audio. Captions and sound analysis are included in recording history. Analysis saved in projects and separate files stays with those files.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Clear Waveform Cache") {
                    scanning = true
                    Task { await WaveformPeakCache.shared.clear(); refresh = UUID() }
                }.disabled(scanning).accessibilityIdentifier("storage.clear")
                Button("Refresh") { refresh = UUID() }.disabled(scanning).accessibilityIdentifier("storage.refresh")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("storage.done")
            }
        }
        .padding(16).frame(minWidth: 470, idealWidth: 540, minHeight: 420, idealHeight: 640)
        .shortcutScope("Local Storage")
        .task(id: refresh) {
            guard preview == nil else { return }
            scanning = true
            issue = nil
            defer { if !Task.isCancelled { scanning = false } }
            do {
                let open = NSDocumentController.shared.documents.compactMap(\.fileURL)
                let report = try await LocalStorageReport.inspect(LocalRetention(defaults), bookmark: defaults.data(forKey: "takesFolder"), open: open)
                try Task.checkCancellation()
                result = report
            } catch is CancellationError {} catch { issue = error.localizedDescription }
        }
    }
}
