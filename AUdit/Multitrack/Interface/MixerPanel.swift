import SwiftUI

/// One panel per project. Closing a document closes the panel and drops its
/// snapshot of the accessibility tree, including references to old clips.
@MainActor final class MixerPanel: NSWindowController, NSWindowDelegate {
    static let title = "Mixer"
    // All compact controls, the optional width slider and a persistent
    // horizontal scroller must fit before any routing details are opened.
    static let minimumSize = NSSize(width: 446, height: 380)
    private weak var panels: TimelinePanels?

    init(session: TimelineSession) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 910, height: 460),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
        super.init(window: panel)
        panels = session.panels
        panel.title = Self.title
        panel.identifier = .init("AUdit.Surface." + Self.title)
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.contentMinSize = Self.minimumSize
        panel.contentViewController = ShortcutSurface.hosting(MixerView(session: session).defaultAppStorage(session.defaults), sizing: [])
        panel.delegate = self
        panel.center()
        RelatedDocumentWindows.shared.attach(panel, to: session.analysisDocument, title: Self.title)
        panel.setFrameAutosaveName("Timeline Mixer")
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        // Leave the editor's original first responder intact. Closing a
        // background panel must not steal focus from another document.
        if window?.isKeyWindow == true, let editor = panels?.editor, editor.isVisible {
            editor.makeKeyAndOrderFront(nil)
        }
        panels?.mixer = nil
    }
}

extension TimelineSession {
    func toggleMixer() {
        if let mixer = panels.mixer { mixer.close(); panels.mixer = nil }
        else if !project.tracks.isEmpty && timelineNavigationAvailable {
            let mixer = MixerPanel(session: self)
            panels.mixer = mixer
            mixer.showWindow(nil)
            mixer.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// Changes from the inspector, keyboard or an undo can invalidate an
    /// in-progress slider gesture. Never overwrite a newer gain or position.
    func setMixerValue(_ value: Double, replacing previous: Double, track id: UUID?, pan: Bool) {
        guard timelineNavigationAvailable, editingAvailable, value != previous else { return }
        if let id, let track = project.tracks.first(where: { $0.id == id }), !track.locked {
            guard (pan ? track.pan * 100 : track.gainDB) == previous,
                  (pan ? -100.0...100 : -96...24).contains(value) else { return }
            updateTrack(id, action: pan ? "Track Pan" : "Track Gain") {
                if pan { $0.stereoPanning = true; $0.pan = value / 100 }
                else { $0.gainDB = value }
            }
        } else if id == nil, !pan, project.masterGainDB == previous { setMasterGain(value) }
    }

    /// This is the only navigation command in the mixer that edits the
    /// timeline target. A hidden lane must be revealed for explicit selection.
    func selectMixerTrackInTimeline(_ id: UUID) {
        guard timelineNavigationAvailable, documentAllowsEdits(),
              project.tracks.contains(where: { $0.id == id }) else { return }
        // A compact inspector can replace the editor. Remount it, then
        // use the same scroll and one-shot responder request as Option–Down.
        // This changes only the document's responder. The mixer stays key.
        panels.expanded = false
        selectTrack(id)
    }
}

struct MixerView: View {
    let session: TimelineSession
    // The mixer borrows the current lane only when first opened. This
    // identity survives a rename, reordering and edits in the timeline.
    @State private var target: UUID?
    @State private var width = 168.0
    @State private var display = false
    // Store only indices, never track identities. Reordering or replacing
    // a project may give the same viewport entirely different channels.
    @State private var visibleStrips: Range<Int>?
    // nil denotes the master, which has no track ID.
    @State private var expanded = Set<UUID?>()

    static func command(_ name: String, _ label: String, _ action: String = "Activate") -> ShortcutTarget {
        ShortcutTarget(kind: "control", context: MixerPanel.title, name: name, action: action, label: label)
    }

    static var targets: Set<ShortcutTarget> {
        var targets = TrackShortcutCatalogue.controls(MixerPanel.title, [
            "mixer.previous": "Previous Strip", "mixer.next": "Next Strip", "mixer.bankBack": "Previous Bank",
            "mixer.bankForward": "Next Bank", "mixer.track": "Go to Strip", "mixer.return": "Back to Editor",
            "mixer.display": "Mixer Display", "mixer.selectInTimeline": "Select in Timeline",
            "strip.select": "Focus Strip", "strip.solo": "Solo", "strip.arm": "Arm for Recording",
            "strip.setupInput": "Set Up Input…",
            "strip.mute": "Mute", "strip.inserts": "Track Inserts", "strip.settings": "Track Settings",
            "strip.details": "Track Details", "master.details": "Master Details", "strip.routing": "Routing and Sends",
            "master.inserts": "Master Inserts", "strip.reset": "Reset Track Hold", "master.reset": "Reset Master Hold"
        ], focus: ["strip.pan": "Pan", "strip.gain": "Track Gain", "master.gain": "Master Gain"])
        for (name, label) in ["strip.pan.slider": "Pan", "strip.gain.slider": "Track Gain",
                              "master.gain.slider": "Master Gain", "mixer.width": "Strip Width"] {
            for action in ["Increase", "Decrease"] { targets.insert(command(name, label, action)) }
        }
        return targets
    }

    var body: some View {
        GeometryReader { geometry in
            let rows = TrackStatus(session).rows
            let ids = rows.map(\.id)
            let preferred = target ?? session.preferredTimelineLane
            let active = ids.firstIndex { $0 == preferred } ?? 0
            let names = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.title) })
            let gutter = NSScroller.preferredScrollerStyle == .legacy
                ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
            let available = max(1, geometry.size.width - 24 - gutter)
            let stripWidth = min(width, available / 2)
            let count = max(1, Int(available / stripWidth) - 1)
            let mounted = visibleStrips ?? 0..<(count + 2)
            // A vertical scroll moves all channel rows together. Only tracks
            // scroll horizontally, so master is always at the right edge.
            ScrollViewReader { proxy in
                let browse: (UUID) -> Void = { id in
                    guard ids.contains(id) else { return }
                    target = id
                    proxy.scrollTo(id)
                }
                VStack(spacing: 8) {
                    navigation(rows: rows, active: active, count: count, wide: available >= 625, browse: browse)
                    if display { displayOptions }
                    Divider().accessibilityHidden(true)
                    ScrollView(.vertical) {
                        // Let the faders share spare height. Reserve space
                        // for open routing controls before requiring a scroll.
                        let controls: CGFloat = (display ? 250 : 216) + (expanded.isEmpty ? 0 : 170)
                        let height = max(100, geometry.size.height - controls - gutter)
                        HStack(alignment: .top, spacing: 4) {
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: 0) {
                                    ForEach(rows) { row in
                                        MixerStrip(session: session, row: row, active: row.number == active + 1,
                                                   names: names, height: height, browse: { browse(row.id) },
                                                   details: isExpanded(row.id), nearby: mounted.contains(row.number - 1))
                                            .frame(width: stripWidth).id(row.id)
                                    }
                                }
                            }
                            // Keep a real, addressable header for every track. Only
                            // nearby strips need live controls. Include one strip on
                            // each side for keyboard traversal and fractional widths.
                            .onScrollGeometryChange(for: Range<Int>.self) { scroll in
                                let rect = scroll.visibleRect
                                let first = max(0, Int(floor(rect.minX / stripWidth)) - 1)
                                let end = max(first, Int(ceil(rect.maxX / stripWidth)) + 1)
                                return first..<end
                            } action: { _, range in
                                visibleStrips = range
                            }
                            .accessibilityLabel("Tracks")
                            MixerStrip(session: session, row: nil, active: false, names: [:], height: height,
                                       browse: {}, details: isExpanded(nil))
                                .frame(width: stripWidth)
                        }
                    }
                }
                .onChange(of: ids, initial: true) {
                    expanded = expanded.filter { id in id.map(ids.contains) ?? true }
                    if let target, ids.contains(target) { return }
                    if ids.indices.contains(active) { browse(ids[active]) }
                    else { target = nil }
                }
                .onChange(of: stripWidth) {
                    if let target { proxy.scrollTo(target) }
                }
            }
            .padding(10)
            .controlSize(.small)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private func isExpanded(_ id: UUID?) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) }, set: { open in
            if open { expanded.insert(id) }
            else { expanded.remove(id) }
        })
    }

    private var displayOptions: some View {
        HStack {
            Text("Strip Width").accessibilityHidden(true)
            Slider(value: $width, in: 144...280, step: 8) { Text("Strip Width") }
                .labelsHidden().frame(maxWidth: 280)
                .accessibilityIdentifier("mixer.width")
                .accessibilityValue("\(Int(width)) points")
            Text("\(Int(width)) pt").monospacedDigit().accessibilityHidden(true)
            Spacer()
        }
    }

    private func navigation(rows: [TrackStatus.Row], active: Int, count: Int, wide: Bool,
                            browse: @escaping (UUID) -> Void) -> some View {
        let bank = active / count * count
        let valid = rows.indices.contains(active)
        return HStack(spacing: 6) {
            Button("Previous Strip", systemImage: "chevron.left") { if active > 0 { browse(rows[active - 1].id) } }
                .accessibilityIdentifier("mixer.previous")
                .disabled(active == 0).labelStyle(.iconOnly).helpTag("Focus the previous strip.")
            Button("Next Strip", systemImage: "chevron.right") { if active + 1 < rows.count { browse(rows[active + 1].id) } }
                .accessibilityIdentifier("mixer.next")
                .disabled(active + 1 >= rows.count).labelStyle(.iconOnly).helpTag("Focus the next strip.")
            if valid {
                Picker("Go to Strip", selection: Binding(get: { rows[active].id }, set: { browse($0) })) {
                    ForEach(rows) { Text($0.title).tag($0.id) }
                }
                .labelsHidden().accessibilityIdentifier("mixer.track")
                .frame(minWidth: 0, maxWidth: 260, alignment: .leading)
            }
            Button("Select in Timeline") {
                if valid { session.selectMixerTrackInTimeline(rows[active].id) }
            }
            .accessibilityIdentifier("mixer.selectInTimeline")
            .disabled(!valid || !session.timelineNavigationAvailable || !session.documentAllowsEdits())
            .fixedSize()
            Spacer(minLength: 0)
            Toggle("Mixer Display", systemImage: "slider.horizontal.3", isOn: $display)
                .toggleStyle(.button).labelStyle(.iconOnly)
                .accessibilityIdentifier("mixer.display").helpTag("Show or hide strip width.")
                .revealShortcuts(Self.targets.filter { $0.controlName == "mixer.width" }, whenExpanded: $display)
            Button {
                if let editor = session.panels.editor, editor.isVisible { editor.makeKeyAndOrderFront(nil) }
            } label: {
                if wide { Label("Back to Editor", systemImage: "waveform").lineLimit(1) }
                else { Image(systemName: "waveform") }
            }
            .accessibilityLabel("Back to Editor")
            .accessibilityIdentifier("mixer.return")
            .helpTag("Return to the editor without changing the selection.")
        }
        .shortcutAction(Self.command("mixer.bankBack", "Previous Bank"), enabled: bank >= count) {
            if rows.indices.contains(bank - count) { browse(rows[bank - count].id) }
        }
        .shortcutAction(Self.command("mixer.bankForward", "Next Bank"), enabled: bank + count < rows.count) {
            if rows.indices.contains(bank + count) { browse(rows[bank + count].id) }
        }
        .mixerGroup("navigation", label: "Mixer navigation")
    }
}

extension View {
    /// The native controls keep their identifiers and roles inside the
    /// group. A meter update never changes an enclosing group's value.
    func mixerGroup(_ id: String, label: String, value: String = "") -> some View {
        accessibilityElement(children: .contain)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityIdentifier("mixer.group." + id)
    }
}
