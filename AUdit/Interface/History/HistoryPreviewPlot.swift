import SwiftUI

struct HistoryPreviewPlot: View {
    let id: UUID
    let snapshot: DocumentUndoHistory.AudioSnapshot
    let comparisonDuration: Double
    var audition: Range<Double>?
    var playbackTime: Double?

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var result: (request: Request, overview: HistoryPreviewOverview)?
    @State private var failed: Request?

    private enum Request: Hashable {
        case waveform(entry: UUID, samples: UUID)
        case timeline(entry: UUID, media: ObjectIdentifier)
    }

    // Track the entry and underlying media identity in the overview request. A new audition
    // range or playback cursor can repaint overlays without re-reading the source.
    private var request: Request {
        switch snapshot {
        case let .waveform(clip, _, _): .waveform(entry: id, samples: clip.sampleIdentity)
        case let .timeline(project, _, _): .timeline(entry: id, media: ObjectIdentifier(project.archivedMedia))
        }
    }

    var body: some View {
        let request = request
        ZStack {
            Canvas { context, size in
                drawBackground(context, size: size)
                if result?.request == request, let overview = result?.overview {
                    draw(overview, context: context, size: size)
                }
            }
            Canvas { context, size in
                drawMarkers(context, size: size)
            }
            if result?.request == request, case let .timeline(project, _, _) = snapshot {
                laneLabels(for: project)
            }
            if snapshot.historyFrameCount == 0 {
                Text(emptyLabel).foregroundStyle(.secondary)
            } else if failed == request {
                Label("Overview unavailable", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else if result?.request != request {
                ProgressView("Preparing overview").controlSize(.small)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(.rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)) }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("history.overview")
        .accessibilityLabel(graphLabel)
        .accessibilityValue(graphValue)
        // Publish a completed or failed overview only for the active render task.
        // Cancellation during a change of version is ordinary UI behavior.
        .task(id: request) {
            guard snapshot.historyFrameCount > 0 else { return }
            do {
                let overview = try await HistoryPreviewOverview.build(snapshot)
                try Task.checkCancellation()
                result = (request, overview)
                failed = nil
            } catch {
                guard !Task.isCancelled else { return }
                failed = request
            }
        }
    }

    private var graphLabel: String {
        switch snapshot {
        case .waveform: "Waveform overview"
        case .timeline: "Track and clip overview"
        }
    }

    private var emptyLabel: String {
        switch snapshot {
        case .waveform: "No audio"
        case .timeline: "No clips"
        }
    }

    private var graphValue: String {
        if snapshot.historyFrameCount == 0 { return emptyLabel }
        if failed == request { return "Overview unavailable" }
        if result?.request != request { return "Preparing overview" }
        let description: String
        switch snapshot {
        case let .waveform(clip, _, _):
            description = clip.channelCount == 1 ? "Mono" : "\(clip.channelCount.formatted()) channels"
        case let .timeline(project, _, _):
            let count = project.tracks.count
            var summary = count == 1 ? "1 track" : "\(count.formatted()) tracks"
            if count > HistoryPreviewOverview.maximumLanes {
                summary += ", grouped in \(HistoryPreviewOverview.maximumLanes.formatted()) lanes"
            } else if !project.tracks.isEmpty {
                let audible = Set(project.audibleTracks.map(\.id))
                let labels = TrackNames(tracks: project.tracks)
                let names = project.tracks.map { track in
                    audible.contains(track.id) ? labels[track] : "\(labels[track]) (inaudible)"
                }
                summary += ". " + names.formatted(.list(type: .and))
            }
            if !project.missingMedia.isEmpty { summary += ", missing media" }
            description = summary
        }
        let rate = snapshot.historySampleRate
        let position = EditorTime.spoken(snapshot.historyPosition, rate: rate, units: "seconds")
        let range = snapshot.historySelection
        let context = "\(description). Version playhead at \(position)."
        if !range.isEmpty, range.count < snapshot.historyFrameCount {
            let start = EditorTime.spoken(range.lowerBound, rate: rate, units: "seconds")
            let finish = EditorTime.spoken(range.upperBound, rate: rate, units: "seconds")
            return "\(context) Selection from \(start) to \(finish)."
        }
        return context
    }

    @ViewBuilder
    private func laneLabels(for project: TimelineProject) -> some View {
        if !project.tracks.isEmpty, project.tracks.count <= HistoryPreviewOverview.maximumLanes {
            let audible = Set(project.audibleTracks.map(\.id))
            let labels = TrackNames(tracks: project.tracks)
            GeometryReader { geometry in
                let laneHeight = geometry.size.height / CGFloat(project.tracks.count)
                if laneHeight >= 26 {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(project.tracks) { track in
                            HStack(spacing: 4) {
                                if !audible.contains(track.id) { Image(systemName: "speaker.slash") }
                                Text(labels[track]).lineLimit(1)
                            }
                            .font(.caption)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(nsColor: .textBackgroundColor).opacity(0.94), in: .rect(cornerRadius: 3))
                            .padding([.leading, .top], 6)
                            .frame(maxWidth: min(184, geometry.size.width / 2), minHeight: laneHeight, maxHeight: laneHeight,
                                   alignment: .topLeading)
                        }
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    // Plot both versions against the comparison duration. A shorter version ends sooner on
    // the shared horizontal scale.
    private func x(_ seconds: Double, width: CGFloat) -> CGFloat {
        guard comparisonDuration.isFinite, comparisonDuration > 0 else { return 0 }
        return width * min(1, max(0, seconds / comparisonDuration))
    }

    private func drawBackground(_ context: GraphicsContext, size: CGSize) {
        let graphEnd = x(snapshot.historyDuration, width: size.width)
        if graphEnd < size.width {
            let remainder = CGRect(x: graphEnd, y: 0, width: size.width - graphEnd, height: size.height)
            context.fill(Path(remainder), with: .color(Color(nsColor: .windowBackgroundColor)))
        }
        for tick in [0.25, 0.5, 0.75] {
            let column = size.width * tick
            line(context, at: column, height: size.height, ink: Color(nsColor: .separatorColor))
        }
        if let audition, graphEnd > 0 {
            let start = x(audition.lowerBound, width: size.width)
            let end = min(graphEnd, x(audition.upperBound, width: size.width))
            if end > start {
                let area = CGRect(x: start, y: 0, width: end - start, height: size.height)
                context.fill(Path(area), with: .color(.accentColor.opacity(contrast == .increased ? 0.24 : 0.12)))
                context.fill(Path(CGRect(x: start, y: 0, width: end - start, height: 3)), with: .color(.accentColor))
            }
        }
    }

    private func draw(_ overview: HistoryPreviewOverview, context: GraphicsContext, size: CGSize) {
        let width = x(snapshot.historyDuration, width: size.width)
        switch overview {
        case let .waveform(channels):
            guard !channels.isEmpty else { return }
            let laneHeight = size.height / CGFloat(channels.count)
            for (index, samples) in channels.enumerated() {
                let middle = (CGFloat(index) + 0.5) * laneHeight
                let amplitude = max(0, laneHeight * 0.42)
                var baseline = Path()
                baseline.move(to: CGPoint(x: 0, y: middle))
                baseline.addLine(to: CGPoint(x: width, y: middle))
                context.stroke(baseline, with: .color(Color(nsColor: .separatorColor)), lineWidth: 1)
                let step = width / CGFloat(max(1, samples.count))
                var signal = Path()
                for (column, bin) in samples.enumerated() where bin.low != 0 || bin.high != 0 {
                    let center = (CGFloat(column) + 0.5) * step
                    let top = middle - CGFloat(min(1, max(-1, bin.high))) * amplitude
                    let bottom = middle - CGFloat(min(1, max(-1, bin.low))) * amplitude
                    let padding = max(0, (1 - (bottom - top)) / 2)
                    signal.move(to: CGPoint(x: center, y: top - padding))
                    signal.addLine(to: CGPoint(x: center, y: bottom + padding))
                }
                context.stroke(signal, with: .color(.primary), lineWidth: max(1, step))
            }
        case let .timeline(lanes):
            guard !lanes.isEmpty else { return }
            let step = width / CGFloat(HistoryPreviewOverview.columns)
            let laneHeight = size.height / CGFloat(lanes.count)
            let inset = min(4, laneHeight * 0.20)
            for (index, lane) in lanes.enumerated() {
                let top = laneHeight * CGFloat(index)
                if index > 0 {
                    let boundary = Path(CGRect(x: 0, y: top, width: width, height: 1))
                    context.fill(boundary, with: .color(Color(nsColor: .separatorColor)))
                }
                for span in lane {
                    let length = CGFloat(span.columns.count) * step
                    let rect = CGRect(x: CGFloat(span.columns.lowerBound) * step, y: top + inset,
                                      width: length - min(1, length * 0.25), height: max(1, laneHeight - 2 * inset))
                    let shape = Path(roundedRect: rect, cornerRadius: 2)
                    switch span.kind {
                    case .audible: context.fill(shape, with: .color(.accentColor.opacity(contrast == .increased ? 0.9 : 0.7)))
                    case .inactive: context.stroke(shape, with: .color(.secondary), lineWidth: 1)
                    case .missing: context.stroke(shape, with: .color(.primary), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    }
                }
            }
        }
    }

    private func drawMarkers(_ context: GraphicsContext, size: CGSize) {
        guard snapshot.historyFrameCount > 0 else { return }
        let selection = snapshot.historySelection
        let rate = snapshot.historySampleRate
        if !selection.isEmpty, selection.count < snapshot.historyFrameCount {
            for (frame, hook) in [(selection.lowerBound, 5.0), (selection.upperBound, -5.0)] {
                let edge = min(size.width - 1, max(1, x(Double(frame) / rate, width: size.width)))
                var bracket = Path()
                bracket.move(to: CGPoint(x: edge + hook, y: 5))
                bracket.addLine(to: CGPoint(x: edge, y: 5))
                bracket.addLine(to: CGPoint(x: edge, y: size.height - 5))
                bracket.addLine(to: CGPoint(x: edge + hook, y: size.height - 5))
                context.stroke(bracket, with: .color(Color(nsColor: .textBackgroundColor)), lineWidth: 3.5)
                context.stroke(bracket, with: .color(.primary), lineWidth: 1.25)
            }
        }
        let position = Double(snapshot.historyPosition) / rate
        if let playbackTime {
            let column = min(size.width - 1, max(1, x(playbackTime, width: size.width)))
            line(context, at: column, height: size.height, ink: Color(nsColor: .textBackgroundColor), style: .init(lineWidth: 4))
            line(context, at: column, height: size.height, ink: .accentColor, style: .init(lineWidth: 2))
        } else if position > 0, position < snapshot.historyDuration {
            let column = x(position, width: size.width)
            line(context, at: column, height: size.height, ink: .secondary, style: .init(lineWidth: 1, dash: [3, 3]))
        }
    }

    private func line(_ context: GraphicsContext, at column: CGFloat, height: CGFloat, ink: Color,
                      style: StrokeStyle = .init(lineWidth: 1)) {
        var stroke = Path()
        stroke.move(to: CGPoint(x: column, y: 0))
        stroke.addLine(to: CGPoint(x: column, y: height))
        context.stroke(stroke, with: .color(ink), style: style)
    }
}
