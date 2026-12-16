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
                } else if let project {
                    Text(project.overrides(key: key) ? "Set in this project" : "Uses AUdit Settings")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(bookmark == nil ? "Application default" : (missing ? "Not located on this Mac" : (path.isEmpty ? "Reading folder…" : path)))
                    .font(.callout).textSelection(.enabled)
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
                    Button(project == nil ? "Reset" : "Use AUdit Setting") { bookmark = nil }
                        .disabled(saving || !(project?.overrides(key: key) ?? (bookmark != nil)))
                        .accessibilityLabel((project == nil ? "Reset " : "Use AUdit setting for ") + title).accessibilityIdentifier(key + ".reset")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
        // Resolve a saved folder bookmark for display. The persisted bookmark is the
        // capability used by storage code, while the path is a description for the user.
        }.task(id: bookmark) {
            path = ""
            guard let bookmark, !bookmark.isEmpty else { return }
            let resolved = (try? await WorkingFolders.displayPath(for: bookmark)) ?? "Unavailable folder"
            if !Task.isCancelled { path = resolved }
        }
    }
}

struct StorageSettings: View {
    let defaults: UserDefaults
    @AppStorage("recoveryDelay") private var delay = 60
    @AppStorage("minimumRecordingSpaceMB") private var minimum = 0
    @AppStorage("archivedTakeRetention") private var days = 0
    @AppStorage(WaveformSession.preference) private var rememberSessions = false
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    @AppStorage(WorkPrivacy.analysis) private var analysis = true
    @AppStorage(WorkPrivacy.commands) private var commands = true
    @State private var privacy = false
    @State private var managingSessions = false
    @State private var reporting = false
    @AppStorage("waveformCacheMiB") private var cacheBudget = 32
    @AppStorage("keepRecordingHistory") private var keepHistory = true
    @State private var reviewing = false
    @State private var scratchSpace = ""
    @State private var recordingSpace = ""
    @AppStorage("scratchFolder") private var scratchBookmark: Data?
    @AppStorage("takesFolder") private var recordingBookmark: Data?
    var body: some View {
        VStack(spacing: 0) {
            SharedSetting("Waveform sessions on this Mac", pane: .storage, key: WaveformSession.preference) {
                GroupBox("Waveform sessions") {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Remember waveform sessions", isOn: $rememberSessions)
                            .accessibilityLabel("Remember waveform sessions")
                            .accessibilityIdentifier(WaveformSession.preference)
                        Text("Reopen saved sounds with their playhead, selection, zoom, pending edits and undo history. History can include deleted audio and takes up space on this Mac.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Manage Saved Sessions…") { managingSessions = true }
                            .accessibilityIdentifier("clearWaveformSessions")
                            .helpTag("Review saved history on this Mac and move selected sessions to the Trash.")
                            .sheet(isPresented: $managingSessions) { SavedSessionsView() }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                }
            }.padding([.horizontal, .top], 16)
            Form {
                Section("Privacy") {
                    if let navigation {
                        Button("Review Privacy…") { privacy = true }
                            .accessibilityIdentifier("privacy.review")
                            .sheet(isPresented: $privacy) { PrivacyReview(navigation: navigation) }
                    }
                    Toggle("Remember Run Command searches and commands", isOn: $commands)
                        .accessibilityIdentifier(WorkPrivacy.commands)
                    Toggle("Keep analysis between scopes and with new takes", isOn: $analysis)
                        .accessibilityIdentifier(WorkPrivacy.analysis)
                }
                Section("Working storage") {
                    WorkingFolderField("Scratch folder", key: "scratchFolder", defaults: defaults)
                    Text("AUdit uses the system temporary folder for larger edits and audio processing. Choose a folder on another drive to put temporary writes there. If the drive is unavailable, new work uses the system folder.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if !scratchSpace.isEmpty { LabeledContent("Scratch disk", value: scratchSpace) }
                    WorkingFolderField("Recording folder", key: "takesFolder", defaults: defaults)
                    if !recordingSpace.isEmpty { LabeledContent("Recording disk", value: recordingSpace) }
                    TextField("Minimum free space before recording (MB)", value: $minimum, format: .number)
                        .onSubmit { minimum = min(1_000_000, max(0, minimum)) }
                }
                Section("Local storage") {
                    Button("Review Local Storage…") { reporting = true }
                        .accessibilityIdentifier("storage.review")
                        .sheet(isPresented: $reporting) { StorageReportView(defaults: defaults) }
                    Toggle("Save recording history with new takes", isOn: $keepHistory)
                        .accessibilityIdentifier("keepRecordingHistory")
                    Text("Turn this off to keep events and captions out of new take folders. Audio and recovery information are still saved.")
                        .font(.callout).foregroundStyle(.secondary)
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
                    RetentionPicker("Keep recorded levels and warnings", key: "eventRetention")
                    RetentionPicker("Keep recorded captions and sound analysis", key: "analysisRetention")
                    Text("AUdit checks these limits at launch. Open sessions, pending edits, rack originals, interrupted takes and recording markers are protected.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("Recovery") {
                    TextField("Document recovery interval (seconds)", value: $delay, format: .number)
                        .onSubmit { delay = min(3600, max(5, delay)) }
                        // Update the live NSDocumentController as well as the persisted value.
                        // Autosave scheduling already in use should see the same supported
                        // interval.
                        .onChange(of: delay) {
                            if defaults === UserDefaults.standard {
                                NSDocumentController.shared.autosavingDelay = TimeInterval(min(3600, max(5, delay)))
                            }
                        }
                    SharedSetting("Archived take retention on this Mac", pane: .storage, key: "archivedTakeRetention") {
                        Picker("Keep archived take backups", selection: $days) {
                            Text("Indefinitely").tag(0)
                            ForEach([7, 30, 90, 365], id: \.self) { Text("\($0) days").tag($0) }
                        }
                        Text("Only takes with a verified archive copy are eligible for automatic removal to the Trash.")
                            .foregroundStyle(.secondary)
                    }
                    Button("Review Recoverable Takes…") { reviewing = true }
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
