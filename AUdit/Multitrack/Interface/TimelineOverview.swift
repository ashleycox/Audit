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

/// Retained names let existing shortcut layouts use the same operations
/// after the project buttons moved to the toolbar and main menus.
@MainActor enum TimelineWorkspaceButtons {
    static var targets: Set<ShortcutTarget> {
        TrackShortcutCatalogue.controls("Multitrack", [
            "timeline.mixer": "Mixer",
            "timeline.overview": "Show Project Overview", "timeline.inspector": "Show Project Inspector",
            "overview.head": "Show Playhead", "overview.selection": "Show Selection", "overview.clip": "Show Selected Clip"
        ])
    }
}

struct TimelineOverview: View {
    let session: TimelineSession
    var compact: Bool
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
                .frame(height: compact ? 21 : 40)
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
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Overview controls")
        .accessibilityIdentifier("timeline.overviewControls")
        .accessibilityHidden(!session.panels.overview || session.duration == 0)
    }

    private func jump(_ label: String, icon: String, frame: Int?, id: String) -> some View {
        Button(label, systemImage: icon) {
            if let frame { session.centreOverview(on: frame) }
        }
        .accessibilityIdentifier("overview." + id)
        .hoverHelpTag(label)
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
