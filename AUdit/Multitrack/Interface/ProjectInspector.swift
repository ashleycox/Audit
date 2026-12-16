import SwiftUI

/// Selection, document details and track status share a single document-owned
/// inspector. A menu command can choose a page without changing the edit target.
enum InspectorPage: String, CaseIterable {
    case follow = "Follow Selection"
    case selection = "Selection Details"
    case document = "Document"
    case markers = "Markers"
    case status = "Track Status"
}

/// Track and clip identities survive a rename, reordering or a move. Keep
/// the ID even while deleted so undo can reveal the same item again.
enum InspectorTarget: Equatable {
    case track(UUID), tracks(Set<UUID>), clip(UUID), marker(InspectorMarker.ID)

    func resolve(in project: TimelineProject) -> (track: TimelineTrack, clip: TimelineRegion?)? {
        switch self {
        case .track(let id):
            guard let track = project.tracks.first(where: { $0.id == id }) else { return nil }
            return (track, nil)
        case .clip(let id):
            for track in project.tracks {
                if let clip = track.regions.first(where: { $0.id == id }) { return (track, clip) }
            }
            return nil
        case .marker, .tracks: return nil
        }
    }
}

extension SelectionEndsTarget {
    var panels: TimelinePanels {
        switch self {
        case .waveform(let session): session.panels
        case .project(let session): session.panels
        }
    }

    var document: NSDocument? {
        switch self {
        case .waveform(let session): session.analysisDocument
        case .project(let session): session.analysisDocument
        }
    }

    func showDocumentDetails() { panels.show(.document, in: self) }

    func performInspectorCommand(_ command: EditorCommand) {
        switch command {
        case .toggleInspector: panels.present(panels.inspector == .closed ? .beside : .closed, for: self)
        case .selectionDetails: panels.show(.selection, in: self)
        case .showTrackStatus: panels.show(.status, in: self)
        default: break
        }
    }

    var currentItem: InspectorTarget? {
        if let pin = panels.pin { return pin }
        switch self {
        case .waveform(let session):
            if selection.isEmpty, session.transportLabel != "Playing", !session.dictation.active,
               session.cues.contains(session.position) {
                return .marker(.document(session.position))
            }
            return nil
        case .project(let session): return panels.target(session)
        }
    }
}

@MainActor @Observable final class TimelinePanels {
    enum Location { case closed, beside, detached }
    @ObservationIgnored var mixer: MixerPanel?
    var overview = false
    var envelopes = Set<UUID>()
    var pointSelection = [UUID: AutomationSelection]()
    var inspector = Location.closed
    var page = InspectorPage.follow
    var expanded = false
    var pin: InspectorTarget?
    var selectedMarker: InspectorMarker.ID?
    @ObservationIgnored weak var editor: NSWindow?
    @ObservationIgnored private var detached: NSWindowController?
    @ObservationIgnored private var observer: CloseObserver?

    func target(_ session: TimelineSession) -> InspectorTarget? {
        if let pin { return pin }
        if let id = session.selectedRegion { return .clip(id) }
        if session.selection.isEmpty, !session.playing, !session.recording, !session.checkingInputs,
           session.project.projectCues.contains(where: { $0.frame == session.position }) {
            return .marker(.document(session.position))
        }
        if session.selectedTracks.count > 1 { return .tracks(session.selectedTracks) }
        return session.selectedTrack.map { .track($0.id) }
    }

    func show(_ page: InspectorPage, in target: SelectionEndsTarget) {
        if inspector == .closed { present(.beside, for: target) }
        self.page = page
        expanded = true
        // Only an explicit command should bring a separate panel forward.
        if inspector == .detached { detached?.window?.makeKeyAndOrderFront(nil) }
    }

    func present(_ location: Location, in session: TimelineSession) {
        present(location, for: .project(session))
    }

    func present(_ location: Location, for target: SelectionEndsTarget) {
        guard location != inspector else { return }
        let previous = page
        close()
        inspector = location
        guard location != .closed else { return }
        page = previous
        guard location == .detached else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 346, height: 600),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 290, height: 245)
        panel.title = "Inspector"
        // Keep the saved shortcut scope and window location for existing layouts.
        panel.identifier = .init("AUdit.Surface." + ProjectInspector.title)
        panel.contentViewController = ShortcutSurface.hosting(ProjectInspector(target: target)
            .defaultAppStorage(target.defaults), sizing: [])
        panel.isFloatingPanel = true
        panel.center()
        RelatedDocumentWindows.shared.attach(panel, to: target.document, title: panel.title)
        panel.setFrameAutosaveName("Timeline Inspector")
        let controller = NSWindowController(window: panel)
        observer = CloseObserver(owner: self)
        panel.delegate = observer
        detached = controller
        controller.showWindow(nil)
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        detached?.window?.delegate = nil
        detached?.close()
        didClose()
    }

    private func didClose() {
        observer = nil
        detached = nil
        inspector = .closed
        expanded = false
        page = .follow
    }

    private final class CloseObserver: NSObject, NSWindowDelegate {
        weak var owner: TimelinePanels?
        init(owner: TimelinePanels) { self.owner = owner }
        func windowWillClose(_ notification: Notification) { owner?.didClose() }
    }

    func returnToEditor(_ session: TimelineSession, track: UUID? = nil) {
        if let editor, editor.isVisible, !editor.isKeyWindow { editor.makeKeyAndOrderFront(nil) }
        session.requestTrackFocus(track ?? session.preferredTimelineLane)
    }

    func back(to target: SelectionEndsTarget) {
        expanded = false
        guard let window = editor as? DocumentWindow else { return }
        if inspector == .detached, window.isVisible { window.makeKeyAndOrderFront(nil) }
        // The compact layout must remount its editing responder before we
        // can give it focus. Never change the selection just to move focus.
        window.contentView?.layoutSubtreeIfNeeded()
        _ = window.focusAudioEditor()
    }
}

struct TimelineEditorReference: NSViewRepresentable {
    let panels: TimelinePanels
    final class Reference: NSView {
        weak var panels: TimelinePanels?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { panels?.editor = window }
        }
    }
    func makeNSView(context: Context) -> Reference {
        let reference = Reference()
        reference.panels = panels
        return reference
    }
    func updateNSView(_ view: Reference, context: Context) { view.panels = panels }
}

enum TrackColour: String, CaseIterable {
    case red = "Red", orange = "Orange", yellow = "Yellow", green = "Green", blue = "Blue", purple = "Purple", pink = "Pink"
    var shade: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        }
    }
}

/// The editor and inspector have the same positions in both document modes.
/// A small window shows a single summary until the user explicitly asks for
/// details, leaving the drawing and its keyboard responder in place.
struct DocumentWorkspace<Editor: View>: View {
    let target: SelectionEndsTarget
    @ViewBuilder var editor: () -> Editor

    var body: some View {
        GeometryReader { geometry in
            let panels = target.panels
            let shown = panels.inspector == .beside
            let beside = EditorPaneLayout.sideInspector(in: geometry.size)
            let compact = shown && !beside
            let layout = beside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                if !compact || !panels.expanded {
                    editor().frame(maxWidth: .infinity, maxHeight: .infinity)
                    if shown { Divider() }
                }
                if shown {
                    if compact && !panels.expanded {
                        HStack(spacing: 8) {
                            Button("Inspector", systemImage: "sidebar.right") { panels.expanded = true }
                                .accessibilityIdentifier("inspector.details")
                            Text(summary).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            InspectorActions(target: target)
                        }
                        .controlSize(.small)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .inspectorGroup(panels)
                    } else {
                        ProjectInspector(target: target).frame(width: beside ? EditorPaneLayout.inspectorWidth : nil)
                    }
                }
            }
            .background {
                TimelineEditorReference(panels: panels)
                EditorControlShortcuts(target: target)
            }
            .onChange(of: beside && panels.expanded) { _, clearExpansion in
                // An explicit inspector command in a wide window must not
                // hide the editor on the next resize.
                if clearExpansion { panels.expanded = false }
            }
        }
    }

    private var summary: String {
        if target.panels.page != .follow { return target.panels.page.rawValue }
        if case .project(let session) = target, let item = target.currentItem {
            if case .tracks(let ids) = item { return "\(ids.count) tracks" }
            if let pair = item.resolve(in: session.project) { return pair.clip?.name ?? session.trackNames[pair.track] }
        }
        if case .marker = target.currentItem { return "Marker" }
        if target.panels.pin != nil { return "Item removed" }
        return target.selection.isEmpty ? "Document" : "Selection"
    }
}

private extension View {
    func inspectorGroup(_ panels: TimelinePanels) -> some View {
        accessibilityElement(children: .contain)
            .accessibilityLabel("Inspector")
            .accessibilityValue(panels.page == .follow && panels.pin != nil ? "Pinned" : panels.page.rawValue)
            .accessibilityIdentifier("inspector.panel")
    }
}

private struct InspectorActions: View {
    let target: SelectionEndsTarget

    var body: some View {
        let panels = target.panels
        let floating = panels.inspector == .detached
        HStack(spacing: 10) {
            if panels.page == .follow, let item = target.currentItem {
                Button(panels.pin == nil ? "Pin Item" : "Unpin Item", systemImage: panels.pin == nil ? "pin" : "pin.fill") {
                    panels.pin = panels.pin == nil ? item : nil
                }
                .accessibilityIdentifier("inspector.pin")
                .helpTag(panels.pin == nil ? "Keep this item in the inspector." : "Follow the editor selection.")
            }
            Button(floating ? "Dock Inspector" : "Move to Window",
                   systemImage: floating ? "sidebar.right" : "macwindow.on.rectangle") {
                panels.present(floating ? .beside : .detached, for: target)
            }
            .accessibilityIdentifier("inspector.place")
            .helpTag(floating ? "Dock the inspector." : "Move the inspector to a separate window.")
            Button("Close Inspector", systemImage: "xmark") {
                panels.close()
                panels.back(to: target)
            }
                .accessibilityIdentifier("inspector.close")
                .helpTag("Close the inspector.")
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .controlSize(.small).fixedSize()
    }
}

struct ProjectInspector: View {
    static let title = "Project Inspector"

    let target: SelectionEndsTarget
    private var panels: TimelinePanels { target.panels }

    init(target: SelectionEndsTarget) { self.target = target }
    init(session: TimelineSession) { target = .project(session) }

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                Picker("Inspector page", selection: Binding(get: { panels.page }, set: { page in
                    panels.page = page
                })) {
                    ForEach(InspectorPage.allCases, id: \.self) { page in
                        if page != .status || project != nil {
                            Text(page == .follow && panels.pin != nil ? "Pinned Item" : page.rawValue).tag(page)
                        }
                    }
                }
                .labelsHidden().accessibilityIdentifier("inspector.page")
                Spacer(minLength: 0)
                InspectorActions(target: target)
            }
            Divider()
            if panels.page == .status, let project {
                TrackStatusView(session: project) { id in
                    panels.expanded = false
                    panels.returnToEditor(project, track: id)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        content
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(3)
                }
            }
            Divider()
            Button("Back to Editor") { panels.back(to: target) }
                .accessibilityIdentifier("inspector.return")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.small)
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
        .inspectorGroup(panels)
    }

    private var project: TimelineSession? {
        if case .project(let session) = target { return session }
        return nil
    }

    @ViewBuilder private var content: some View {
        switch panels.page {
        case .document: InspectorDocument(target: target)
        case .selection: InspectorSelection(target: target)
        case .markers: InspectorMarkers(target: target)
        case .status: EmptyView()
        case .follow:
            if case .marker(let id) = target.currentItem {
                InspectorMarkers(target: target, following: id)
            } else if let project, let selected = target.currentItem {
                InspectorTracks(session: project, item: selected)
            } else if !target.selection.isEmpty {
                InspectorSelection(target: target)
            } else {
                InspectorDocument(target: target)
            }
        }
    }
}

extension ProjectInspector {
    /// The floating panel can show either editor. A docked panel registers
    /// only its own controls so a waveform never offers track-only keys.
    static var targets: Set<ShortcutTarget> {
        let sharedButtons = [
            "inspector.pin": "Pin Item", "inspector.page": "Inspector page", "inspector.place": "Move Inspector",
            "inspector.close": "Close Inspector", "inspector.return": "Back to Editor",
            "inspector.marker": "Marker", "inspector.goMarker": "Go to Marker"
        ]
        let sharedFields = [
            "inspector.start": "Selection start", "inspector.finish": "Selection finish",
            "inspector.markerName": "Marker name", "inspector.markerFrame": "Marker position"
        ]
        let projectButtons = [
            "inspector.parent": "Pin Track", "inspector.reveal": "Show in Timeline",
            "inspector.settings": "Track Settings", "inspector.clip": "Clip Settings",
            "inspector.effects": "Track Effects", "inspector.colour": "Track colour",
            "inspector.status": "Track Status", "inspector.input": "Input", "inspector.output": "Output",
            "inspector.firstChannel": "First channel", "inspector.channelCount": "Input channels",
            "inspector.overlap": "Overlap", "inspector.inShape": "Fade in curve", "inspector.outShape": "Fade out curve"
        ]
        let projectFields = [
            "inspector.masterGain": "Master gain", "inspector.trackName": "Track name", "inspector.pan": "Pan",
            "inspector.trackGain": "Track gain", "inspector.clipGain": "Clip gain", "inspector.clip.start": "Clip position",
            "inspector.clip.lower": "Source start", "inspector.clip.upper": "Source finish",
            "inspector.clip.fadeIn": "Fade in", "inspector.clip.fadeOut": "Fade out"
        ]
        let soundFields = [
            "inspector.rate": "Resample (Hz)", "inspector.tag.TITLE": "Title",
            "inspector.tag.ARTIST": "Artist", "inspector.tag.ALBUM": "Album"
        ]
        var result = Set<ShortcutTarget>()
        for scope in [title, "Multitrack", "Waveform"] {
            var buttons = sharedButtons
            var fields = sharedFields
            var tools: [EditorCommand] = [.fileInformation, .exportSound, .playbackOutput, .readLevels, .showEditStatus,
                                          .browseUndoHistory, .browseAnalysis, .showActivity, .measureCut]
            if scope != title { buttons["inspector.details"] = "Show Inspector Details" }
            if scope != "Waveform" {
                buttons.merge(projectButtons, uniquingKeysWith: { _, value in value })
                fields.merge(projectFields, uniquingKeysWith: { _, value in value })
                tools += [.editMasterChain, .measureCutAllTracks]
            }
            if scope != "Multitrack" {
                fields.merge(soundFields, uniquingKeysWith: { _, value in value })
                tools.append(.soundStatistics)
            }
            for command in tools { buttons["inspector.tool." + command.rawValue] = command.title }
            result.formUnion(TrackShortcutCatalogue.controls(scope, buttons, focus: fields))
        }
        return result
    }
}
