import AppKit
import SwiftUI

struct WorkingFolderField: View {
    let key: String
    let title: String
    @AppStorage private var bookmark: Data?
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @State private var path = ""
    @State private var saving = false
    @State private var error: String?
    init(_ title: String, key: String, defaults: UserDefaults) {
        self.key = key
        self.title = title
        _bookmark = AppStorage(key, store: defaults)
    }
    var body: some View {
        let project = navigation?.project
        let missing = project?.needsLocalFolder(key) == true
        LabeledContent(title) {
            VStack(alignment: .trailing) {
                if missing || path == "Unavailable folder" {
                    Text(key == "scratchFolder" ? "Folder unavailable. Using the system temporary folder." :
                         "Folder unavailable. Choose a folder before writing.")
                        .foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(bookmark == nil ? "Application default" : (path.isEmpty ? "Reading folder…" : path))
                        .font(.callout).textSelection(.enabled)
                }
                HStack {
                    Button(missing ? "Locate on This Mac…" : "Choose…") {
                        let panel = NSOpenPanel()
                        panel.title = title
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        if panel.runModal() == .OK, let url = panel.url {
                            saving = true
                            Task {
                                defer { saving = false }
                                do {
                                    let data = try await WorkingFolders.selectedFolderBookmark(url)
                                    if let project { project.selectFolder(data, for: key) }
                                    else { bookmark = data }
                                    error = nil
                                }
                                catch { self.error = error.localizedDescription }
                            }
                        }
                    }.disabled(saving).accessibilityLabel((missing ? "Locate on This Mac, " : "Choose ") + title).accessibilityIdentifier(key + ".choose")
                    if project == nil {
                        Button("Reset") {
                            // Use the same review and undo as Reset Setting.
                            if let navigation, let entry = navigation.entries.first(where: { $0.key == key }) {
                                navigation.requestReset([entry])
                            } else {
                                bookmark = nil
                            }
                        }
                        .disabled(saving || bookmark == nil)
                        .accessibilityLabel("Reset " + title)
                        .accessibilityIdentifier(key + ".reset")
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
        // Resolve a saved folder bookmark for display. The persisted bookmark is the
        // capability used by storage code, while the path is a description for the user.
        }.projectSetting(key, busy: saving)
        .task(id: bookmark) {
            path = ""
            guard let bookmark, !bookmark.isEmpty else { return }
            let resolved = (try? await WorkingFolders.displayPath(for: bookmark)) ?? "Unavailable folder"
            if !Task.isCancelled { path = resolved }
        }
    }
}

struct StorageSettings: View {
    let defaults: UserDefaults
    @AppStorage("minimumRecordingSpaceMB") private var minimum = 0
    @AppStorage(WaveformSession.preference) private var rememberSessions = false
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @AppStorage(WorkPrivacy.analysis) private var analysis = true
    @AppStorage(WorkPrivacy.commands) private var commands = true
    @State private var privacy = false
    @State private var managingSessions = false
    @State private var reporting = false
    @AppStorage("waveformCacheMiB") private var cacheBudget = 32
    @State private var scratchSpace = ""
    @State private var recordingSpace = ""
    @AppStorage("scratchFolder") private var scratchBookmark: Data?
    @AppStorage("takesFolder") private var recordingBookmark: Data?
    var body: some View {
        // All groups share one scroll view so recovery controls remain
        // reachable at the minimum window height and larger text sizes.
        VStack(spacing: 0) {
            Form {
                Section("Waveform sessions") {
                    SharedSetting("Waveform sessions on this Mac", pane: .storage, key: WaveformSession.preference) {
                        Toggle("Remember waveform sessions", isOn: $rememberSessions)
                            .accessibilityLabel("Remember waveform sessions")
                            .accessibilityIdentifier(WaveformSession.preference)
                        Text("Restore your place, edits and undo history when reopening a sound. History can include deleted audio.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Manage Saved Sessions…") { managingSessions = true }
                            .accessibilityIdentifier("clearWaveformSessions")
                            .helpTag("Review saved history on this Mac and move selected sessions to the Trash.")
                            .sheet(isPresented: $managingSessions) { SavedSessionsView() }
                    }
                }
                SettingsSection(.privacy) {
                    if let navigation {
                        Button("Review Privacy…") { privacy = true }
                            .accessibilityIdentifier("privacy.review")
                            .sheet(isPresented: $privacy) { PrivacyReview(navigation: navigation) }
                    }
                    Toggle("Remember Run Command searches and commands", isOn: $commands)
                        .settingIdentifier(WorkPrivacy.commands)
                    Toggle("Keep analysis between scopes and with new takes", isOn: $analysis)
                        .settingIdentifier(WorkPrivacy.analysis)
                }
                Section("Working storage") {
                    WorkingFolderField("Scratch folder", key: "scratchFolder", defaults: defaults)
                    Text("AUdit uses the system temporary folder unless you choose another folder for large edits.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !scratchSpace.isEmpty { LabeledContent("Scratch disk", value: scratchSpace) }
                    WorkingFolderField("Recording folder", key: "takesFolder", defaults: defaults)
                    if !recordingSpace.isEmpty { LabeledContent("Recording disk", value: recordingSpace) }
                    TextField("Minimum free space before recording (MB)", value: $minimum, format: .number)
                        .settingIdentifier("minimumRecordingSpaceMB")
                        .onSubmit { minimum = min(1_000_000, max(0, minimum)) }
                }
                SettingsSection(.localStorage) {
                    Button("Review Local Storage…") { reporting = true }
                        .accessibilityIdentifier("storage.review")
                        .sheet(isPresented: $reporting) { StorageReportView(defaults: defaults) }
                    RecordingHistoryFields()
                    SharedSetting("Waveform cache on this Mac", pane: .storage, key: "waveformCacheMiB") {
                        TextField("Waveform cache (MiB)", value: $cacheBudget, format: .number)
                            .accessibilityIdentifier("waveformCacheMiB")
                            .onSubmit { cacheBudget = min(1024, max(0, cacheBudget)) }
                            .onChange(of: cacheBudget) {
                                guard defaults === UserDefaults.standard else { return }
                                let budget = WaveformPeakCache.budget(in: defaults)
                                Task { await WaveformPeakCache.shared.clear(limit: budget) }
                            }
                    }
                    RetentionPicker("Keep waveform sessions", key: "sessionRetention")
                    Text("AUdit checks these limits at launch. Open sessions, pending edits, rack originals, interrupted takes and recording markers are protected.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped)
        }
        .task(id: scratchBookmark) {
            do { scratchSpace = try await WorkingFolders.space(bookmark: scratchBookmark, recording: false) }
            catch { scratchSpace = error.localizedDescription }
        }
        .task(id: recordingBookmark) {
            do { recordingSpace = try await WorkingFolders.space(bookmark: recordingBookmark, recording: true) }
            catch { recordingSpace = error.localizedDescription }
        }
    }
}

/// Recording and Storage show the same controls. Both read the window's
/// domain so an inherited project preference stays inherited until edited.
struct RecordingHistoryFields: View {
    @AppStorage("keepRecordingHistory") private var keepHistory = true

    var body: some View {
        Toggle("Save recording history with new takes", isOn: $keepHistory)
            .settingIdentifier("keepRecordingHistory")
        Text("Turning this off omits events and captions. AUdit still saves the audio and recovery information.")
            .font(.callout).foregroundStyle(.secondary)
        RetentionPicker("Keep recorded levels and warnings", key: "eventRetention")
        RetentionPicker("Keep recorded captions and sound analysis", key: "analysisRetention")
    }
}

struct ArchivedTakeFields: View {
    let defaults: UserDefaults
    @AppStorage("archivedTakeRetention") private var days = 0
    @State private var reviewing = false

    var body: some View {
        SharedSetting("Archived take retention on this Mac", pane: .general, key: "archivedTakeRetention") {
            Picker("Keep archived take backups", selection: $days) {
                Text("Indefinitely").tag(0)
                ForEach([7, 30, 90, 365], id: \.self) { Text("\($0) days").tag($0) }
            }.accessibilityIdentifier("archivedTakeRetention")
            Text("AUdit checks the archive copy before moving the original to the Trash.")
                .foregroundStyle(.secondary)
        }
        Button("Review Recoverable Takes…") { reviewing = true }
            .sheet(isPresented: $reviewing) { RecoveryBrowser(defaults: defaults) }
    }
}

struct RecoveryBrowser: View {
    let defaults: UserDefaults
    @Environment(\.dismiss) var dismiss
    @State private var takes: [RecoverableTake] = []
    @State private var restoring: RecoverableTake?
    @State private var history: RecoverableTake?
    @State private var scanning = true
    @State private var selected: URL?
    @State private var message = ""
    @State private var playing = false
    @State private var loading = false
    @State private var player = AudioTransport()
    @State private var job: Task<Void, Never>?
    private var current: RecoverableTake? { takes.first { $0.id == selected } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recoverable takes").font(.title2)
            if scanning { Text("Reading the recording folder…") }
            else if takes.isEmpty { Text("No takes found in the selected recording folder.") }
            else {
                let bytes = takes.reduce(Int64(0)) { $0 + Int64($1.bytes) }.formatted(.byteCount(style: .file))
                Text(takes.count == 1 ? "1 take, \(bytes)" : "\(takes.count) takes, \(bytes)")
            }
            List(takes, selection: $selected) { take in
                VStack(alignment: .leading) {
                    Text(take.id.lastPathComponent)
                    Text(take.date.formatted() + " · " + (take.seconds.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) } ?? "Duration unavailable"))
                        .font(.caption)
                    if !take.finished { Text("Unfinished recording").font(.caption).foregroundStyle(.secondary) }
                }.tag(take.id)
            }
            .accessibilityLabel("Recoverable takes")
            if let current { Text(current.account).font(.callout).monospacedDigit().textSelection(.enabled) }
            HStack {
                Button("Reveal in Finder") { if let current { NSWorkspace.shared.activateFileViewerSelecting([current.audio]) } }
                    .disabled(current == nil)
                if current?.hasHistory == true {
                    Button("Recording History…") { stop(); history = current }
                        .disabled(loading).accessibilityIdentifier("recovery.history")
                }
            }
            HStack {
                Button(playing ? "Stop" : "Audition") {
                    if playing { stop() } else if let current {
                        job = Task {
                            do {
                                playing = true
                                let clip = try await TakeRecovery.audition(current)
                                try Task.checkCancellation()
                                try player.start(clip, at: 0, rate: 1, until: clip.frameCount)
                                while player.isRunning { try await Task.sleep(for: .milliseconds(100)) }
                                player.stop()
                                playing = false
                            } catch is CancellationError {} catch { message = error.localizedDescription; playing = false }
                        }
                    }
                }.disabled(current == nil || loading).accessibilityIdentifier("recovery.audition")
                Button("Restore to Project…") {
                    stop()
                    restoring = current
                }.disabled(current == nil || loading).accessibilityIdentifier("recovery.restoreProject")
                Button("Archive Take…") {
                    guard let current else { return }
                    TakeArchive.choose(current, busy: $loading, message: $message)
                }.disabled(current == nil || loading || playing)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if !message.isEmpty { Text(message).textSelection(.enabled) }
        }.padding(20).frame(minWidth: 500, minHeight: 440)
        .background(Color(nsColor: .windowBackgroundColor))
        .shortcutScope("Recoverable Takes")
        .sheet(item: $history) { take in RecordingHistorySheet(take: take) }
        .sheet(item: $restoring) { take in RestoreTakeSheet(take: take) }
        // Playback belongs to the selected archived take and the recovery window. Stop it
        // when the selection or that window goes away.
        .onChange(of: selected) { stop() }.onDisappear { stop() }
        .task {
            defer { scanning = false }
            do {
                takes = try await TakeRecovery.review(bookmark: defaults.data(forKey: "takesFolder"),
                                                      days: defaults.integer(forKey: "archivedTakeRetention"),
                                                      policy: LocalRetention(defaults),
                                                      open: NSDocumentController.shared.documents.compactMap(\.fileURL))
                selected = takes.first?.id
            } catch { message = error.localizedDescription }
        }
    }
    private func stop() { job?.cancel(); player.stop(); playing = false }
}
