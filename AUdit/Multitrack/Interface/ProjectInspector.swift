import SwiftUI

/// A pinned item survives a rename, folder change, track reordering, and a
/// move to another track. Keep the ID even while deleted so Undo restores it.
enum InspectorTarget: Equatable {
    case track(UUID), clip(UUID)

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
        }
    }
}

/// Panel state belongs to one document, independent of the app's key window.
/// A separate inspector is closed with that document, even during recovery.
@MainActor @Observable final class TimelinePanels {
    enum Location { case closed, beside, detached }
    @ObservationIgnored var mixer: MixerPanel?
    var overview = false
    var envelopes = Set<UUID>()
    var pointSelection = [UUID: AutomationSelection]()
    var inspector = Location.closed
    var pin: InspectorTarget?
    @ObservationIgnored weak var editor: NSWindow?
    @ObservationIgnored private var detached: NSWindowController?
    @ObservationIgnored private var observer: CloseObserver?

    func target(_ session: TimelineSession) -> InspectorTarget? {
        if let pin { return pin }
        if let id = session.selectedRegion { return .clip(id) }
        return (session.clipNavigationTrack()?.id ?? session.preferredTimelineLane).map(InspectorTarget.track)
    }

    func present(_ location: Location, in session: TimelineSession) {
        close()
        inspector = location
        guard location == .detached else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 326, height: 495),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 290, height: 245)
        panel.title = ProjectInspector.title
        panel.identifier = .init("AUdit.Surface." + ProjectInspector.title)
        panel.contentViewController = ShortcutSurface.hosting(ProjectInspector(session: session)
            .defaultAppStorage(session.defaults), sizing: [])
        panel.isFloatingPanel = true
        panel.center()
        RelatedDocumentWindows.shared.attach(panel, to: session.analysisDocument, title: ProjectInspector.title)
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
    }

    private final class CloseObserver: NSObject, NSWindowDelegate {
        weak var owner: TimelinePanels?
        init(owner: TimelinePanels) { self.owner = owner }
        func windowWillClose(_ notification: Notification) { owner?.didClose() }
    }

    func returnToEditor(_ session: TimelineSession, track: UUID? = nil) {
        if let editor, !editor.isKeyWindow { editor.makeKeyAndOrderFront(nil) }
        session.requestTrackFocus(track ?? session.preferredTimelineLane)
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

struct ProjectInspector: View {
    static let title = "Project Inspector"
    static var targets: Set<ShortcutTarget> {
        let controls = [
            "inspector.pin": "Pin Item", "inspector.parent": "Pin Track",
            "inspector.place": "Move Inspector", "inspector.close": "Close Inspector",
            "inspector.return": "Return to Editor", "inspector.reveal": "Show in Timeline",
            "inspector.settings": "Track Settings", "inspector.clip": "Clip Settings",
            "inspector.effects": "Track Effects", "inspector.colour": "Track colour"
        ]
        return TrackShortcutCatalogue.controls(title, controls).union(TrackShortcutCatalogue.controls("Multitrack", controls))
    }

    let session: TimelineSession
    var replacesEditor = false
    private var panels: TimelinePanels { session.panels }
    private var floating: Bool { panels.inspector == .detached }
    private var available: Bool { session.timelineNavigationAvailable && session.editingAvailable }

    var body: some View {
        let target = panels.target(session)
        let item = target?.resolve(in: session.project)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(panels.pin == nil ? "Following selection" : "Pinned").font(.headline)
                Spacer()
                Button(panels.pin == nil ? "Pin Item" : "Unpin Item", systemImage: panels.pin == nil ? "pin" : "pin.fill") {
                    panels.pin = panels.pin == nil ? target : nil
                }.disabled(target == nil).accessibilityIdentifier("inspector.pin")
                Button(floating ? "Dock Inspector" : "Move to Window",
                       systemImage: floating ? "sidebar.right" : "macwindow.on.rectangle") {
                    panels.present(floating ? .beside : .detached, in: session)
                }.accessibilityIdentifier("inspector.place")
                Button("Close Inspector", systemImage: "xmark") { panels.close() }
                    .accessibilityIdentifier("inspector.close")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .controlSize(.small)
            Divider()
            ScrollView {
                if let item {
                    details(track: item.track, clip: item.clip)
                } else {
                    Text(panels.pin == nil ? "Select a track or clip." : "This item was removed. Unpin to follow the selection.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            Button("Return to Editor") {
                if replacesEditor { panels.close() }
                panels.returnToEditor(session)
            }
            .accessibilityIdentifier("inspector.return")
            .disabled(!session.timelineNavigationAvailable)
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder private func details(track: TimelineTrack, clip: TimelineRegion?) -> some View {
        let row = TrackStatus(session).rows.first { $0.id == track.id }
        VStack(alignment: .leading, spacing: 8) {
            if let clip {
                Text(clip.name).font(.title3.weight(.semibold)).textSelection(.enabled)
                Text(row?.title ?? track.name)
                LabeledContent("Timeline", value: "\(clip.start)–\(clip.end)")
                LabeledContent("Source", value: "\(clip.source.lowerBound)–\(clip.source.upperBound)")
                LabeledContent("Fades", value: "\(clip.fadeIn) in · \(clip.fadeOut) out")
                Text("All positions and lengths in frames").font(.caption).foregroundStyle(.secondary)
                LabeledContent("Clip gain", value: "\(clip.gainDB.formatted()) dB")
                HStack {
                    Button("Clip Settings…") {
                        session.trackDialog = .clipSettings(track: track.id, region: clip)
                    }.disabled(!available || track.locked).accessibilityIdentifier("inspector.clip")
                    Button("Pin Track") { panels.pin = .track(track.id) }.accessibilityIdentifier("inspector.parent")
                }
                Divider()
            } else {
                Text(row?.title ?? track.name).font(.title3.weight(.semibold)).textSelection(.enabled)
            }
            if let folder = track.folderID { Text(session.folderPath(folder)).foregroundStyle(.secondary) }
            Text(row?.state ?? "")
            LabeledContent("Clips", value: track.regions.count.formatted())
            LabeledContent("Track gain", value: "\(track.gainDB.formatted()) dB")
            LabeledContent("Pan", value: track.pan.formatted(.percent))
            Picker("Track colour", selection: Binding(get: { track.colour ?? "" }, set: { value in
                session.updateTrack(track.id, action: "Track Colour") { $0.colour = value.isEmpty ? nil : value }
            })) {
                Text("None").tag("")
                ForEach(TrackColour.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
            }.disabled(!available || track.locked).accessibilityIdentifier("inspector.colour")
            HStack {
                Button("Track Settings…") { session.performTrackMenuCommand(.trackSettings, trackID: track.id) }
                    .disabled(!session.canPerformTrackMenuCommand(.trackSettings, trackID: track.id))
                    .accessibilityIdentifier("inspector.settings")
                Button("Track Effects…") { session.performTrackMenuCommand(.trackEffects, trackID: track.id) }
                    .disabled(!session.canPerformTrackMenuCommand(.trackEffects, trackID: track.id))
                    .accessibilityIdentifier("inspector.effects")
            }
            Button("Show in Timeline") {
                session.selectTrack(track.id)
                if let clip {
                    session.selectedRegion = clip.id
                    session.selection = clip.start..<clip.end
                    session.centreOverview(on: clip.start + clip.source.count / 2)
                }
                if replacesEditor { panels.close() }
                panels.returnToEditor(session, track: track.id)
            }
            .disabled(!session.timelineNavigationAvailable || !session.documentAllowsEdits())
            .accessibilityIdentifier("inspector.reveal")
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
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
