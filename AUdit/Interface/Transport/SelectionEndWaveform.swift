import SwiftUI

struct SelectionEndWaveform: View {
    enum Source: Sendable {
        case clip(AudioClip, channels: [Int])
        case mix(TimelineProject, UUID, unavailable: Set<PluginDescriptor>, check: Task<Set<PluginDescriptor>, Error>?)

        var revision: UUID {
            switch self {
            case .clip(let clip, _): clip.sampleIdentity
            case .mix(_, let revision, _, _): revision
            }
        }

        var unavailablePlugins: Set<PluginDescriptor> {
            switch self {
            case .clip: []
            case .mix(_, _, let unavailable, _): unavailable
            }
        }

        var channels: [Int] {
            switch self {
            case .clip(_, let included): included
            case .mix: [0, 1]
            }
        }

        @concurrent func peaks(in range: Range<Int>, width: Int) async throws -> WaveformPeaks {
            switch self {
            case .clip(let clip, _): return try await WaveformPeaks.build(clip: clip, range: range, width: width)
            case .mix(let project, _, let unavailable, let check):
                let omitted = try await check?.value ?? unavailable
                try Task.checkCancellation()
                let audio = try await TimelineMixer.renderPreview(project.playbackSnapshot(omitting: omitted), within: range)
                return try await WaveformPeaks.build(clip: audio, range: 0..<audio.frameCount, width: width)
            }
        }
    }

    private struct Request: Hashable {
        let revision: UUID
        let range: Range<Int>
        let width: Int
        let unavailablePlugins: Set<PluginDescriptor>
    }

    let source: Source
    let context: Range<Int>
    let selection: Range<Int>
    let boundary: Int
    let start: Bool
    var centred = false
    @State private var rendered: (Request, WaveformPeaks)?
    @State private var unavailable: Request?
    private var display = EditorDisplay()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geometry in
                // Key the peak request to source revision, inspected frames and display
                // width. A selection move or resize must request bins for the new scale.
                let request = Request(revision: source.revision, range: context, width: max(1, Int(geometry.size.width.rounded(.up))),
                                      unavailablePlugins: source.unavailablePlugins)
                Canvas { canvas, size in
                    draw(canvas, size: size)
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .accessibilityHidden(true)
                .task(id: request) {
                    guard !request.range.isEmpty else { return }
                    do {
                        let peaks = try await source.peaks(in: request.range, width: request.width)
                        try Task.checkCancellation()
                        rendered = (request, peaks)
                        unavailable = nil
                    } catch is CancellationError {
                    } catch {
                        if !Task.isCancelled { unavailable = request }
                    }
                }
            }.frame(height: 60)
            let peak = peakSummary
            let name = start ? "Start waveform context" : "Finish waveform context"
            Text(peak).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .accessibilityRepresentation {
                    Text("\(name), frames \(context.lowerBound.formatted()) to \(context.upperBound.formatted()). \(peak)")
                }
        }
    }

    private func matchesContext(_ request: Request) -> Bool {
        request.revision == source.revision && request.range == context && request.unavailablePlugins == source.unavailablePlugins
    }

    private var peakSummary: String {
        if let unavailable, matchesContext(unavailable) { return "Waveform unavailable" }
        // Only announce peaks belonging to the inspected context. Until that request
        // finishes, report whether audio is unavailable or still loading.
        guard let (loaded, peaks) = rendered, matchesContext(loaded) else {
            return context.isEmpty ? "No audio" : "Measuring waveform…"
        }
        let signals = source.channels.compactMap { index in
            peaks.signals.indices.contains(index) ? peaks.signals[index] : nil
        }
        guard let peak = signals.map(\.peak).max() else { return "No audio" }
        if peak == 0 {
            if signals.contains(where: \.hasNonfiniteSamples) { return "Peak unavailable" }
            return "Silence"
        }
        let level = (20 * log10(peak)).formatted(.number.precision(.fractionLength(1)))
        return "Peak \(level) dBFS"
    }

    private func draw(_ canvas: GraphicsContext, size: CGSize) {
        canvas.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.065, green: 0.085, blue: 0.11)))
        guard !context.isEmpty, size.width > 2 else { return }
        // When reviewing a join, reserve blank space at file edges. The
        // join stays at the visual centre even if only one side is audible.
        let reach = max(boundary - context.lowerBound, context.upperBound - boundary)
        let width = centred && reach > 0 ? size.width * CGFloat(context.count) / (2 * CGFloat(reach)) : size.width
        let scale = WaveformTimeScale(range: context, width: width)
        let offset = centred ? size.width / 2 - scale.x(at: boundary) : 0
        let portion = selection.clamped(to: context)
        if !portion.isEmpty {
            let x = offset + scale.x(at: portion.lowerBound)
            let highlight = CGRect(x: x, y: 0, width: offset + scale.x(at: portion.upperBound) - x, height: size.height)
            canvas.fill(Path(highlight), with: .color(.blue.opacity(display.highContrast ? 0.44 : 0.26)))
        }

        let middle = size.height / 2
        let zero = Path { path in
            path.move(to: CGPoint(x: 0, y: middle))
            path.addLine(to: CGPoint(x: size.width, y: middle))
        }
        canvas.stroke(zero, with: .color(.white.opacity(display.highContrast ? 0.55 : 0.26)), lineWidth: 1)
        if let (loaded, peaks) = rendered, matchesContext(loaded) {
            let channels = source.channels.compactMap { peaks.channels.indices.contains($0) ? peaks.channels[$0] : nil }
            if let bins = channels.first, !bins.isEmpty {
                let amplitude = size.height * 0.43
                let step = width / CGFloat(bins.count)
                let path = Path { path in
                    for index in bins.indices {
                        let low = channels.reduce(Float(0)) { min($0, $1[index].low) }
                        let high = channels.reduce(Float(0)) { max($0, $1[index].high) }
                        let x = offset + (CGFloat(index) + 0.5) * step
                        path.move(to: CGPoint(x: x, y: middle - CGFloat(min(1, high)) * amplitude))
                        path.addLine(to: CGPoint(x: x, y: middle - CGFloat(max(-1, low)) * amplitude))
                    }
                }
                canvas.stroke(path, with: .color(WaveColour.jade.color), lineWidth: max(1, step))
            }
        }
        let x = min(size.width - 2, max(2, offset + scale.x(at: boundary)))
        EditorGuide.bracket(in: canvas, x: x, top: 3, bottom: size.height - 3, startsSelection: start,
                            width: display.guideWidth, ink: .white, backing: .black)
    }
}
