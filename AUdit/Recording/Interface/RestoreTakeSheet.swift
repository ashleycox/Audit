import AppKit
import SwiftUI

struct RestoreTakeSheet: View {
    let take: RecoverableTake
    var showDocument: @MainActor (NSDocument) -> Void = { $0.showWindows() }
    @Environment(\.dismiss) private var dismiss
    @State private var source: RestorableTake?
    @State private var documents: [NSDocument] = []
    @State private var target: ObjectIdentifier?
    @State private var mapping: [UUID: RestorableTake.Destination] = [:]
    @State private var playing: UUID?
    @State private var player = AudioTransport()
    @State private var audition: Task<Void, Never>?
    @State private var restore: Task<Void, Never>?
    @State private var error: String?
    @State private var restoring = false
    private var document: NSDocument? { documents.first { ObjectIdentifier($0) == target } }
    private var timeline: TimelineSession? { document?.activeTimeline }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Restore recorded take").font(.title2)
            Text(take.id.lastPathComponent).lineLimit(2).textSelection(.enabled)
            if let source {
                Picker("Destination project", selection: $target) {
                    Text("New project").tag(nil as ObjectIdentifier?)
                    ForEach(documents, id: \.self) { document in
                        Text(document.displayName).tag(Optional(ObjectIdentifier(document)))
                    }
                }.disabled(restoring)
                Text("Recording position: \(source.startFrame.formatted()) frames at \(source.clip.sampleRate.formatted()) Hz. Each input keeps its timing correction.")
                    .font(.callout).foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(source.inputs) { input in
                            VStack(alignment: .leading, spacing: 5) {
                                ViewThatFits(in: .horizontal) {
                                    HStack {
                                        Text(input.displayName).font(.headline).fixedSize()
                                        Spacer(minLength: 8)
                                        routeControls(input, source: source)
                                    }
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(input.displayName).font(.headline)
                                        HStack { routeControls(input, source: source) }
                                    }
                                }
                                let rate = timeline?.rate ?? source.clip.sampleRate
                                if let frame = try? source.placement(of: input, at: rate) {
                                    let start = "Frame " + max(0, frame).formatted() + " at " + rate.formatted() + " Hz"
                                    Text(input.routeDescription + " · " + start).font(.callout)
                                } else { Text(input.routeDescription).font(.callout) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Divider()
                        }
                    }.padding(8)
                }.border(.quaternary)
            } else if error == nil { ProgressView("Reading recorded inputs…") }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if restoring { ProgressView().controlSize(.small); Text("Preparing tracks…") }
                Spacer()
                Button("Cancel") { restore?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Restore") { beginRestore() }.keyboardShortcut(.defaultAction)
                    .disabled(restoring || source == nil || !mapping.values.contains { $0 != .skip })
            }
        }
        .padding(20).frame(minWidth: 480, minHeight: 340)
        .background(Color(nsColor: .windowBackgroundColor))
        .shortcutScope("Restore Recorded Take")
        .task {
            do {
                let loaded = try await RestorableTake.read(take)
                try Task.checkCancellation()
                documents = NSDocumentController.shared.documents.filter { $0.activeTimeline?.editingAvailable == true }
                let owner = ApplicationActions.lastEditorWindow?.windowController?.document as? NSDocument
                if let owner, documents.contains(where: { $0 === owner }) { target = ObjectIdentifier(owner) }
                source = loaded
                mapping = loaded.defaultMapping(in: timeline?.project ?? TimelineProject())
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
        .onChange(of: target) {
            if let source { mapping = source.defaultMapping(in: timeline?.project ?? TimelineProject()) }
        }
        .onDisappear { stopListening(); restore?.cancel() }
    }

    @ViewBuilder private func routeControls(_ input: RestorableTake.Input, source: RestorableTake) -> some View {
        Picker("Destination for " + input.displayName, selection: Binding(get: { mapping[input.id] ?? .skip }, set: { mapping[input.id] = $0 })) {
            Text("New track").tag(RestorableTake.Destination.newTrack)
            ForEach(timeline?.project.tracks.filter { !$0.locked } ?? []) { track in
                Text(timeline?.trackNames[track] ?? track.name).tag(RestorableTake.Destination.track(track.id))
            }
            Text("Skip input").tag(RestorableTake.Destination.skip)
        }.labelsHidden().accessibilityLabel("Destination for " + input.displayName)
            .accessibilityIdentifier("restore.destination." + input.id.uuidString)
            .disabled(restoring)
        Button(playing == input.id ? "Stop" : "Audition") { listen(input, source: source) }
            .accessibilityIdentifier("restore.audition." + input.id.uuidString)
            .accessibilityLabel((playing == input.id ? "Stop " : "Audition ") + input.displayName)
            .disabled(restoring)
    }

    private func stopListening() { audition?.cancel(); player.stop(); playing = nil }

    private func listen(_ input: RestorableTake.Input, source: RestorableTake) {
        // Stop the current audition before starting another. Selecting the input that is already
        // playing acts as a toggle.
        let wasPlaying = playing == input.id
        stopListening()
        guard !wasPlaying else { return }
        playing = input.id
        audition = Task {
            do {
                let audio = try await source.audition(input)
                try Task.checkCancellation()
                try player.start(audio, at: 0, rate: 1, until: audio.frameCount)
                while player.isRunning { try await Task.sleep(for: .milliseconds(100)) }
                if player.interrupted { error = "The audition output was interrupted." }
                player.stop()
                playing = nil
            } catch is CancellationError {} catch { playing = nil; self.error = error.localizedDescription }
        }
    }

    private func beginRestore() {
        guard let source, !restoring else { return }
        stopListening()
        error = nil
        let destination = document, session = timeline
        let base = session?.project ?? TimelineProject(sampleRate: source.clip.sampleRate)
        // Capture the mapping and project revision before doing background work. Commit can reject
        // a result prepared for a destination that changed in the meantime.
        let revision = session?.revision, routes = mapping
        restoring = true
        restore = Task {
            defer { restoring = false }
            do {
                let edit = try await source.prepare(in: base, mapping: routes)
                try Task.checkCancellation()
                if let destination, let session, let revision {
                    guard NSDocumentController.shared.documents.contains(where: { $0 === destination }), destination.activeTimeline === session else {
                        throw TimelineFailure.invalid("The destination project is no longer open.")
                    }
                    try session.restoreTake(edit, revision: revision)
                    dismiss()
                    showDocument(destination)
                } else {
                    let controller = NSDocumentController.shared
                    let document = TimelineDocument()
                    document.fileType = SoundDocument.projectType
                    document.makeWindowControllers()
                    do {
                        guard let session = document.session else { throw TimelineFailure.invalid("The new project could not be opened.") }
                        session.load(base)
                        try session.restoreTake(edit, revision: session.revision)
                    } catch { document.close(); throw error }
                    controller.addDocument(document)
                    dismiss()
                    showDocument(document)
                }
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}
