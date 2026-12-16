import SwiftUI

extension TimelineSession {
    /// Move the view independently of the playhead. At either end clamp the
    /// entire window instead of losing half its length on each drag update.
    func centreOverview(on frame: Int, original: Range<Int>? = nil) {
        guard canSeekTimelineRuler else { return }
        let length = max(1, min(duration, visibleRange.count))
        let start = min(duration - length, max(0, min(duration, max(0, frame)) - length / 2))
        setTimelineViewport(start..<(start + length), restoring: original)
    }
}

struct TimelineWorkspace<Editor: View>: View {
    let session: TimelineSession
    @ViewBuilder var editor: () -> Editor

    var body: some View {
        GeometryReader { geometry in
            let shown = session.panels.inspector == .beside
            let beside = geometry.size.width >= 755 && geometry.size.height >= 300
            HStack(spacing: 0) {
                if !shown || beside { editor() }
                if shown {
                    if beside { Divider() }
                    ProjectInspector(session: session, replacesEditor: !beside)
                        .frame(width: beside ? 307 : nil)
                }
            }
            .background { TimelineEditorReference(panels: session.panels) }
        }
        .onChange(of: session.captureStarting || session.recording || session.checkingInputs) { _, active in
            if active { session.panels.close() }
        }
    }
}

struct TimelineWorkspaceButtons: View {
    let session: TimelineSession
    static var targets: Set<ShortcutTarget> {
        TrackShortcutCatalogue.controls("Multitrack", [
            "timeline.mixer": "Mixer",
            "timeline.overview": "Show Project Overview", "timeline.inspector": "Show Project Inspector",
            "overview.head": "Show Playhead", "overview.selection": "Show Selection", "overview.clip": "Show Selected Clip"
        ])
    }
    var body: some View {
        HStack(spacing: 8) { actions }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .fixedSize()
    }

    // The overflow menu and the toolbar share the actions and validation.
    @ViewBuilder var actions: some View {
        Button("Automation Lane", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
            if let id = session.preferredTimelineLane { session.toggleAutomationLane(id) }
        }
        .accessibilityIdentifier("envelope.toggle")
        .accessibilityValue(session.preferredTimelineLane.map(session.panels.envelopes.contains) == true ? "Shown" : "Hidden")
        .helpTag("Show or hide automation for the current track.")
        .disabled(!session.timelineNavigationAvailable || session.preferredTimelineLane == nil)
        Button("Mixer", systemImage: "slider.vertical.3") { session.toggleMixer() }
            .accessibilityIdentifier("timeline.mixer")
            .helpTag("Show or close the mixer.")
            .disabled(!session.timelineNavigationAvailable || session.project.tracks.isEmpty)
        Button("Project Overview", systemImage: "rectangle.split.3x3") { session.panels.overview.toggle() }
            .foregroundStyle(session.panels.overview ? Color.accentColor : .primary)
            .accessibilityIdentifier("timeline.overview")
            .accessibilityValue(session.panels.overview ? "Shown" : "Hidden")
            .helpTag("Show or hide a map of all project tracks.")
            .disabled(!session.canSeekTimelineRuler && !session.panels.overview)
        Button("Project Inspector", systemImage: "sidebar.right") {
            session.panels.present(session.panels.inspector == .closed ? .beside : .closed, in: session)
        }
        .foregroundStyle(session.panels.inspector == .closed ? Color.primary : .accentColor)
        .accessibilityIdentifier("timeline.inspector")
        .accessibilityValue(session.panels.inspector == .closed ? "Hidden" : "Shown")
        .helpTag("Show or hide the project inspector.")
        .disabled(!session.timelineNavigationAvailable || session.project.tracks.isEmpty)
    }
}

struct TimelineOverview: View {
    let session: TimelineSession
    @State private var original: Range<Int>?

    var body: some View {
        HStack(spacing: 6) {
            if session.panels.overview, session.duration > 0 {
                GeometryReader { proxy in
                    map
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { drag in
                                let amount = max(0, min(1, drag.location.x / max(1, proxy.size.width)))
                                if original == nil { original = session.visibleRange }
                                session.centreOverview(on: Int(Double(session.duration) * amount), original: original)
                            }
                            .onEnded { _ in original = nil })
                }
                .accessibilityElement()
                .accessibilityLabel("Project overview")
                .accessibilityValue("View \(session.visibleRange.lowerBound) to \(session.visibleRange.upperBound) of \(session.duration) frames")
                .accessibilityAdjustableAction { direction in session.scrollTimelineViewport(forward: direction == .increment) }
                .helpTag("Click or drag to centre the timeline here.")
                .frame(height: 40)
                .overlay(Rectangle().stroke(.separator))
                let clip = session.selectedRegion.flatMap { InspectorTarget.clip($0).resolve(in: session.project)?.clip }
                Group {
                    jump("Show Playhead", icon: "play.fill", frame: session.position, id: "head")
                    jump("Show Selection", icon: "selection.pin.in.out", frame: session.selection.isEmpty ? nil :
                         session.selection.lowerBound + session.selection.count / 2, id: "selection")
                    jump("Show Selected Clip", icon: "waveform", frame: clip.map { $0.start + $0.source.count / 2 }, id: "clip")
                }
                .labelStyle(.iconOnly)
                .controlSize(.small)
            }
        }
        .disabled(!session.canSeekTimelineRuler)
        .padding(.horizontal, 12)
    }

    private func jump(_ label: String, icon: String, frame: Int?, id: String) -> some View {
        Button(label, systemImage: icon) {
            if let frame { session.centreOverview(on: frame) }
        }
        .accessibilityIdentifier("overview." + id)
        .helpTag(label)
        .disabled(frame == nil)
    }

    private var map: some View {
        let tracks = session.project.tracks
        let total = max(1, session.duration)
        let target = session.selectedRegion
        let selected = session.selectedTracks
        let range = session.visibleRange
        let selection = session.selection
        let position = session.position
        return Canvas { context, size in
            let scale = size.width / CGFloat(total)
            let row = size.height / CGFloat(max(1, tracks.count))
            func span(_ frames: Range<Int>) -> CGRect {
                CGRect(x: CGFloat(frames.lowerBound) * scale, y: 0, width: max(1, CGFloat(frames.count) * scale), height: size.height)
            }
            for (index, track) in tracks.enumerated() {
                let shade = track.colour.flatMap(TrackColour.init(rawValue:))?.shade ?? .accentColor
                let colour = selected.contains(track.id) ? shade : .secondary
                for clip in track.regions {
                    var rect = span(clip.start..<clip.end)
                    rect.origin.y = CGFloat(index) * row + min(row * 0.1, 1)
                    rect.size.height = max(1, row * 0.8)
                    context.fill(Path(rect), with: .color(target == clip.id ? .orange : colour.opacity(0.68)))
                }
            }
            if !selection.isEmpty { context.fill(Path(span(selection)), with: .color(.orange.opacity(0.36))) }
            let visible = span(range)
            context.fill(Path(visible), with: .color(.accentColor.opacity(0.16)))
            context.stroke(Path(visible.insetBy(dx: 0.5, dy: 0.5)), with: .color(.primary), lineWidth: 1.5)
            context.fill(Path(span(position..<position)), with: .color(.red))
        }
    }
}
