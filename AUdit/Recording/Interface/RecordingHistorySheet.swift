import AVFAudio
import SwiftUI

struct RecordingHistorySheet: View {
    let take: RecoverableTake
    @Environment(\.dismiss) private var dismiss
    @State private var history: RecordingHistory?
    @State private var filter: RecordingHistory.Entry.Kind?
    @State private var selection: UUID?
    @State private var status = ""
    @State private var restoring = false
    @State private var archiving = false
    @State private var playing = false
    @State private var player = AudioTransport()
    @State private var job: Task<Void, Never>?

    init(take: RecoverableTake, filter: RecordingHistory.Entry.Kind? = nil, event: UUID? = nil) {
        self.take = take
        _filter = State(initialValue: filter)
        _selection = State(initialValue: event)
    }

    private var rows: [RecordingHistory.Entry] {
        history?.entries.filter { filter == nil || $0.kind == filter } ?? []
    }
    private var selected: RecordingHistory.Entry? { rows.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recording history").font(.title2.bold())
            Text(take.id.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Text(take.account).font(.callout).monospacedDigit().textSelection(.enabled)
            if !take.hasHistory, take.recentEvents != nil {
                Text("These events are available only during this session.").foregroundStyle(.secondary)
            }
            Picker("Show events", selection: $filter) {
                Text("All events").tag(nil as RecordingHistory.Entry.Kind?)
                ForEach(RecordingHistory.Entry.Kind.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
            }.accessibilityIdentifier("history.filter")
            if let history {
                List(rows, selection: $selection) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(EditorTime.string(frame: row.range.lowerBound, rate: history.sampleRate) + " · " + row.kind.title)
                            .font(.caption.monospacedDigit())
                        Text(row.kind == .cue && row.text == "User cue" ? "Recording marker" : row.text)
                        Text(row.source).font(.caption).foregroundStyle(.secondary)
                    }.tag(row.id)
                }.accessibilityLabel("Recorded events")
            } else if status.isEmpty { ProgressView("Reading history…") }
            if !status.isEmpty { Text(status).textSelection(.enabled) }
            HStack {
                Button("Restore to Project…") { stop(); restoring = true }
                    .disabled(archiving).accessibilityIdentifier("history.restore")
                Button("Archive Take…") {
                    stop()
                    TakeArchive.choose(take, busy: $archiving, message: $status)
                }.disabled(archiving).accessibilityIdentifier("history.archive")
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([take.audio]) }
                    .accessibilityIdentifier("history.reveal")
            }
            HStack {
                Button(playing ? "Stop Audition" : "Audition Event") {
                    if playing { stop() } else { listen() }
                }.disabled(selected == nil && !playing).accessibilityIdentifier("history.audition")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("history.done")
            }
        }
        .padding(16).frame(minWidth: 456, minHeight: 464)
        .sheet(isPresented: $restoring) { RestoreTakeSheet(take: take) }
        .shortcutScope("Recording History")
        .task {
            do {
                history = try await RecordingHistory.read(take)
                if !rows.contains(where: { $0.id == selection }) { selection = rows.first?.id }
            } catch { status = error.localizedDescription }
        }
        .onChange(of: selection) { stop() }
        .onChange(of: filter) { selectFirst() }
        .onDisappear { stop() }
    }

    private func selectFirst() { stop(); selection = rows.first?.id }
    private func stop() { job?.cancel(); job = nil; player.stop(); playing = false }
    private func listen() {
        guard let selected, let history else { return }
        playing = true
        job = Task {
            do {
                let clip = try await Self.excerpt(from: take.audio, row: selected, rate: history.sampleRate)
                try Task.checkCancellation()
                try player.start(clip, at: 0, rate: 1, until: clip.frameCount)
                while player.isRunning { try await Task.sleep(for: .milliseconds(80)) }
                try Task.checkCancellation()
                stop()
            } catch is CancellationError {} catch { status = error.localizedDescription; stop() }
        }
    }

    @concurrent static func excerpt(from url: URL, row: RecordingHistory.Entry, rate: Double) async throws -> AudioClip {
        let parts = try TakeSegments(url)
        let total = parts.frames
        guard parts.rate == rate, !row.range.isEmpty, row.range.lowerBound >= 0, row.range.upperBound <= total,
              rate > 0, rate <= Double(UInt32.max) else { throw AudioEditError.invalidRange }
        // | row.kind == .cue || row.kind == .level | Point events need some audio before and after
        // them to be useful when auditioned. Caption and sound rows already identify a passage to
        // play.
        let point = row.kind == .warning || row.kind == .cue || row.kind == .level
        let start = point ? max(0, row.range.lowerBound - Int(rate / 4)) : row.range.lowerBound
        let end = point ? row.range.upperBound + min(total - row.range.upperBound, Int(rate * 0.75)) : row.range.upperBound
        return try parts.excerpt(start..<end, selecting: row.channelRange)
    }
}

@MainActor enum TakeArchive {
    static func choose(_ take: RecoverableTake, busy: Binding<Bool>, message: Binding<String>) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        busy.wrappedValue = true
        message.wrappedValue = "Copying and verifying all take files…"
        Task {
            defer { busy.wrappedValue = false }
            do {
                try await TakeRecovery.archive(take, under: parent)
                message.wrappedValue = take.finished ? "Archive verified." : "Archive verified. The original recovery files have been kept."
            } catch { message.wrappedValue = error.localizedDescription }
        }
    }
}
