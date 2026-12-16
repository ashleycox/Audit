import SwiftUI

struct ProjectRecordingButton: View {
    let session: TimelineSession

    var body: some View {
        Button(EditorCommand.setupRecording.title) { session.perform(.setupRecording) }
            .disabled(!session.canPerform(.setupRecording))
            .accessibilityIdentifier("recordSetup.show")
            .helpTag("Choose inputs and check levels without starting a take.")
    }
}

extension TimelineSession {
    /// Keep the sheet attached to the document that originated the command.
    /// Opening or closing a tool must never redirect a take into another project.
    func showRecordingSetup(for trackID: UUID? = nil) -> Bool {
        guard canSetUpRecording, let document = analysisDocument,
              let parent = document.windowControllers.compactMap(\.window).first,
              parent.attachedSheet == nil else { return false }
        if let trackID, !project.tracks.contains(where: { $0.id == trackID && !$0.locked }) { return false }
        halt()
        // Keep the sheet on the editor, where it prevents edits to this
        // project. An explicit request from a detached mixer or inspector
        // should return to that tool without changing the timeline selection.
        let origin = NSApp.keyWindow.flatMap {
            RelatedDocumentWindows.shared.document(for: $0) === document ? $0 : nil
        } ?? parent
        let previous = origin.firstResponder
        let sheet = NSPanel(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        sheet.title = ProjectRecordingView.title
        sheet.isReleasedWhenClosed = false
        let sizes = ProjectRecordingView.sizes(createsTrack: project.tracks.isEmpty)
        let view = ProjectRecordingView(session: self, selecting: trackID, resize: { [weak sheet] in sizes.resize(sheet, expanded: $0) }) { [weak parent, weak sheet] in
            guard let parent, let sheet else { return }
            parent.endSheet(sheet)
        }
        sheet.contentViewController = ShortcutSurface.hosting(view.defaultAppStorage(defaults), sizing: [])
        sheet.contentMinSize = .init(width: 444, height: sizes.compact.height)
        sheet.setContentSize(sizes.compact)
        parent.beginSheet(sheet) { [weak origin, weak parent, weak previous, weak document] _ in
            guard let origin, let parent, let document else { return }
            if origin !== parent {
                // Do not raise a closed tool or steal focus if the user
                // moved to another document while the sheet was open.
                guard origin.isVisible, parent.isKeyWindow || origin.isKeyWindow,
                      RelatedDocumentWindows.shared.document(for: origin) === document else { return }
                origin.makeKeyAndOrderFront(nil)
            }
            if let previous, (previous as? NSView)?.window === origin {
                origin.makeFirstResponder(previous)
            }
        }
        return true
    }
}

/// Work on a draft so a line check, a cancelled sheet or an unavailable
/// device cannot overwrite the saved routing. Keep track IDs and all edits
/// made elsewhere in the project when committing the routing as one undo.
struct ProjectRecordingDraft {
    private(set) var tracks: [TimelineTrack]
    var selection: UUID?

    let createsTrack: Bool
    private let revision: UUID

    @MainActor init(_ session: TimelineSession, selecting trackID: UUID? = nil) {
        tracks = session.project.tracks
        revision = session.revision
        createsTrack = tracks.isEmpty
        if createsTrack {
            // Match Add Track for naming, height, grouping and preferred
            // input. Only the draft knows this track until a take succeeds.
            let track = TimelineTrack(name: "", format: session.newTrackFormat)
            tracks = [session.freshTrack(track, index: 0, group: nil, automaticName: true)]
        }
        selection = trackID ?? session.selectedTrack?.id ?? tracks.first?.id
        if createsTrack { updateNewTrack() }
    }

    private mutating func updateNewTrack() {
        guard let input = tracks[0].input else { tracks[0].armed = false; return }
        // Wider routes retain all their source channels on a stereo mix
        // track. Only a single selected channel needs a mono strip.
        tracks[0].format = input.channels == 1 ? .mono : .stereo
        tracks[0].armed = true
    }

    var track: TimelineTrack? { tracks.first { $0.id == selection } }

    mutating func edit(_ operation: (inout TimelineTrack) -> Void) {
        guard let index = tracks.firstIndex(where: { $0.id == selection }), !tracks[index].locked else { return }
        operation(&tracks[index])
        if createsTrack { updateNewTrack() }
        if tracks[index].input == nil { tracks[index].armed = false }
        if tracks[index].input?.source.isHardware != true { tracks[index].monitorsInput = false }
    }

    @MainActor func apply(to session: TimelineSession) -> Bool {
        guard session.canSetUpRecording, revision == session.revision else { return false }
        // An empty setup has no routing edits to commit. Its track and
        // audio are installed in a single undo step when recording ends.
        if createsTrack { return session.project.tracks.isEmpty }
        guard tracks.map(\.id) == session.project.tracks.map(\.id) else { return false }
        var next = session.project
        var changed = false
        for (index, draft) in tracks.enumerated() {
            let original = next.tracks[index]
            guard original.input != draft.input || original.armed != draft.armed ||
                    original.monitorsInput != draft.monitorsInput else { continue }
            guard !original.locked else { return false }
            changed = true
            next.tracks[index].input = draft.input
            next.tracks[index].armed = draft.armed
            next.tracks[index].monitorsInput = draft.monitorsInput
        }
        return !changed || session.commit(next, action: "Set Up Recording")
    }
}

struct ProjectRecordingView: View {
    static let title = "Set Up Recording"

    /// A first recording has no track list. Avoid leaving its space
    /// between the input controls and the sheet's action buttons.
    static func sizes(createsTrack: Bool) -> SheetDimensions {
        if createsTrack {
            return SheetDimensions(compact: .init(width: 500, height: 312), expanded: .init(width: 500, height: 552))
        }
        return SheetDimensions(compact: .init(width: 540, height: 420), expanded: .init(width: 540, height: 630))
    }

    let session: TimelineSession
    let dismiss: () -> Void
    private let resize: (Bool) -> Void
    private let preview: RecordingPathInventory?
    @State private var draft: ProjectRecordingDraft
    @State private var check = RecordingLevelCheck()
    @State private var options = false
    @State private var message: String?
    @State private var refresh = UUID()

    init(session: TimelineSession, selecting trackID: UUID? = nil, inventory: RecordingPathInventory? = nil,
         resize: @escaping (Bool) -> Void = { _ in }, dismiss: @escaping () -> Void) {
        self.resize = resize
        self.session = session
        self.dismiss = dismiss
        self.preview = inventory ?? session.recordingInventory
        _draft = State(initialValue: ProjectRecordingDraft(session, selecting: trackID))
    }

    private var choices: [InputChoice] { preview?.inputs ?? session.availableInputs }
    private var readiness: ProjectRecordingPlan { session.recordingPlan(for: draft.tracks, available: preview?.inputs) }
    private var ready: Bool { !choices.isEmpty && readiness.canRecord }
    private var levels: RecordingMeters { check.meters }

    private var inputs: [ArmedInput] {
        var project = session.project
        project.tracks = draft.tracks
        let monitored = Set(project.monitoredTracks.map(\.id)).intersection(readiness.routes.keys)
        return session.recordingInputs(draft.tracks.filter(\.armed), monitoring: monitored)
    }

    private var trackList: some View {
        let names = session.trackNames
        let plan = readiness
        return ScrollViewReader { proxy in
            List(draft.tracks, selection: $draft.selection) { track in
                HStack {
                    Text(names[track]).fontWeight(.medium)
                    Spacer()
                    Text(RecordingInputFields.summary(track.input, choices: choices))
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    if track.locked { Text("Locked") }
                    if track.armed {
                        let skipped = plan.skipsTracks && plan.routes[track.id] == nil
                        Text(skipped ? "Will skip" : "Armed").fontWeight(.medium).fixedSize()
                    }
                    if track.monitorsInput && plan.routes[track.id] != nil { Text("Monitor") }
                }
                .accessibilityElement(children: .combine)
                .tag(track.id)
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .accessibilityLabel("Tracks")
            .shortcutField("recordSetup.tracks")
            // Leave a complete Recording Options row above the pinned
            // recording path, even in the smallest setup window.
            .frame(height: CGFloat(min(5, max(3, draft.tracks.count))) * 24 + 4)
            .onAppear {
                if let id = draft.selection { proxy.scrollTo(id) }
            }
        }
    }

    private var startHelp: String {
        if draft.createsTrack {
            return ready ? "Record on a new track at the start of the project." : "Choose an available input for the new track."
        }
        return ready ? "Apply these settings and record at the playhead."
            : "Choose an available input and arm at least one unlocked track."
    }

    private func inputControls(_ track: TimelineTrack) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            RecordingInputFields(route: Binding(get: { draft.track?.input }, set: { route in
                draft.edit { $0.input = route }
            }), choices: choices, width: session.project.format(of: track) == .stereo ? 2 : 1, allowsMultichannel: true)
            HStack {
                if !draft.createsTrack {
                    Toggle("Arm for recording", isOn: Binding(get: { draft.track?.armed ?? false }, set: { armed in
                        draft.edit { $0.armed = armed }
                    }))
                    .disabled(!track.armed && (choices.isEmpty || !session.hasRecordingInput(track, available: choices)))
                    .accessibilityIdentifier("recordSetup.arm")
                    .accessibilityLabel("Arm for recording on " + session.trackNames[track])
                    Spacer()
                }
                Toggle("Monitor input", isOn: Binding(get: { draft.track?.monitorsInput ?? false }, set: { monitor in
                    draft.edit { $0.monitorsInput = monitor }
                })).disabled(track.input?.source.isHardware != true ||
                    (!track.monitorsInput && !session.hasRecordingInput(track, available: choices)))
                    .accessibilityIdentifier("recordSetup.monitor")
                    .accessibilityLabel(draft.createsTrack ? "Monitor input" : "Monitor input on " + session.trackNames[track])
                    .helpTag("Listen to this hardware input through the armed track’s effects.")
            }
        }
        .disabled(track.locked || check.running)
    }

    var body: some View {
        let plan = readiness
        VStack(alignment: .leading, spacing: 12) {
            if draft.createsTrack {
                Text("Record on a new track").font(.headline)
            } else {
                trackList
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let track = draft.track { inputControls(track) }
                    RecordingSetupLevel(check: check, enabled: ready) {
                        startCheck()
                    }
                    if let issue = message ?? check.error {
                        Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                    if !draft.createsTrack && plan.isEmpty {
                        Text(draft.track?.locked == true ? "Unlock this track in Track Settings to change its input." :
                             "Choose an input for each track you want to record and arm it.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    RecordingSetupOptions(expanded: $options, scope: Self.title, project: true) {
                        guard draft.apply(to: session) else {
                            message = "Recording setup changed. Close this sheet and try again."
                            return
                        }
                        check.stop()
                        dismiss()
                        ApplicationActions.run(.showQuickRecording)
                    }
                    .disabled(check.running)
                }
                .padding(4)
            }
            // Keep the destinations by Start Recording even when the
            // channel controls and recording options need to scroll.
            if !plan.isEmpty {
                RecordingPathView(targets: inputTargets, rate: session.rate, defaults: session.defaults,
                                  session: session, plan: draft.createsTrack ? nil : plan,
                                  active: check.running ? levels.current : nil, preview: preview, check: check,
                                  canCheckInput: ready, checkSetup: startCheck)
                    .padding(.horizontal, 4)
            }
            Divider()
            HStack {
                Button("Refresh Inputs") { refresh = UUID() }.accessibilityIdentifier("recordSetup.refresh").disabled(check.running)
                Spacer()
                Button("Cancel") { check.stop(); dismiss() }.keyboardShortcut(.cancelAction)
                if !draft.createsTrack {
                    Button("Done") { apply(start: false) }.accessibilityIdentifier("recordSetup.done")
                }
                Button("Start Recording") { apply(start: true, reviewed: plan) }
                    .disabled(!ready)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("recordSetup.start")
                    .accessibilityValue(draft.createsTrack || plan.isEmpty ? "" : plan.summary)
                    .helpTag(startHelp)
            }
        }
        .padding(16)
        .frame(minWidth: 444, minHeight: Self.sizes(createsTrack: draft.createsTrack).compact.height)
        .shortcutScope(Self.title)
        .task(id: refresh) {
            guard preview == nil else { return }
            await session.refreshInputs()
        }
        .onChange(of: plan) { _, plan in
            if plan.skipsTracks || plan.problem != nil { session.speech.speak(plan.summary) }
        }
        .onChange(of: options) { resize(options) }
        .onDisappear { check.stop() }
    }

    /// Keep display names in the path consistent with the list. Stored
    /// take names continue to use the original editable names.
    private var inputTargets: [RecordingPathSummary.Target] {
        inputs.map { .init(name: $0.name ?? "", route: $0.route, monitor: $0.monitors, numberedName: $0.numberedName) }
    }

    private func startCheck() {
        guard ready else { return }
        check.start(inputs, rate: session.rate, project: session, plan: readiness)
    }

    private func apply(start: Bool, reviewed: ProjectRecordingPlan? = nil) {
        // A pending SwiftUI update can change the device selection between
        // reading Start Recording and activating it. Leave the draft intact.
        if start, !ready || reviewed != readiness {
            message = "The input list changed. Check the armed tracks before recording."
            return
        }
        guard draft.apply(to: session) else {
            message = "Recording setup changed. Close this sheet and try again."
            return
        }
        let stopped = check.stop()
        dismiss()
        if start {
            // Register startup synchronously. Stop and document close can
            // now cancel even while the input check is releasing a device.
            session.startRecording(firstTrack: draft.createsTrack ? draft.track : nil, after: stopped)
        }
    }
}
