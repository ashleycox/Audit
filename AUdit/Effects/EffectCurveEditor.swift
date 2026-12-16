import SwiftUI

struct EffectCurveEditor: View {
    let kind: EffectEnvelope
    @Binding var values: [String: Double]
    let drafts: ProcessingDrafts
    let host: ParameterHost
    var step: UUID?

    var body: some View {
        if kind == .spectrum && values["dynamicSpectrum"] == 1 {
            SpectrumKeyframeEditor(values: $values, drafts: drafts, host: host, step: step)
        } else { CurvePointEditor(kind: kind, values: $values, drafts: drafts, host: host, step: step) }
    }
}

struct CurvePointEditor: View {
    let kind: EffectEnvelope
    @Binding var values: [String: Double]
    let drafts: ProcessingDrafts
    let host: ParameterHost
    let step: UUID?
    @State private var showRange = false
    private var selection: Int {
        get { drafts.selected(step, "effectCurve.point") }
        nonmutating set { drafts.select(newValue, in: step, "effectCurve.point") }
    }
    private var valid: Bool { drafts.validCurve(step) }
    @State private var dragging = false
    private var graphMinimum: Double? {
        guard let value = values["graphMin"], kind.yRange.contains(value), value < kind.yRange.upperBound,
              value < (values["graphMax"] ?? kind.yRange.upperBound) else { return nil }
        return value
    }
    private var graphMaximum: Double? {
        guard let value = values["graphMax"], kind.yRange.contains(value), value > (graphMinimum ?? kind.yRange.lowerBound) else { return nil }
        return value
    }

    var body: some View {
        if let curve = try? kind.read(values) {
            let points = curve.points, index = min(selection, points.count - 1)
            let range = positionRange(at: index, in: points)
            VStack(alignment: .leading, spacing: 8) {
                graph(curve, selected: index).disabled(!valid)
                if kind.logarithmic { graphRange }
                HStack {
                    Picker("Point", selection: Binding(get: { index }, set: { selection = $0 })) {
                        ForEach(points.indices, id: \.self) { Text("\($0 + 1) of \(points.count)").tag($0) }
                    }.accessibilityIdentifier("effectCurve.point")
                    Button("Add Point") {
                        let left = min(index, points.count - 2)
                        let a = points[left].x, b = points[left + 1].x
                        // Insert the new point halfway along the plotted axis and on the
                        // existing curve. Frequency graphs use a geometric midpoint.
                        let x = kind.logarithmic ? sqrt(a * b) : a + (b - a) / 2
                        guard x > a && x < b else { return }
                        var next = points
                        next.insert(EnvelopePoint(x, curve.value(at: x)), at: left + 1)
                        update(next, selecting: left + 1)
                    }.accessibilityIdentifier("effectCurve.add")
                    Button("Remove Point") {
                        var next = points
                        next.remove(at: index)
                        update(next, selecting: min(index, next.count - 1))
                    }.disabled(points.count == 2 || (!kind.logarithmic && range == nil))
                    .accessibilityIdentifier("effectCurve.remove")
                }
                .disabled(!valid)
                // Reset the position halfway between its neighbours, with
                // fixed endpoints for normalised time. A level reset samples
                // the factory curve at the current position.
                let x = points[index].x
                let resetX = initialPosition(index, in: points)
                let initialY = (try? kind.read([:]))?.value(at: x) ?? points[index].y
                ProcessingValue(parameter: .init("effectCurve.position", kind.xLabel, range ?? x...x, resetX),
                                value: Binding(get: { x }, set: { value in
                    guard let range, range.contains(value) else { return }
                    var next = points
                    next[index].x = value
                    update(next, selecting: index)
                }), drafts: drafts, identifier: "effectCurve.position", step: step, labelWidth: 144)
                .disabled(range == nil)
                ProcessingValue(parameter: .init("effectCurve.level", kind.yLabel, kind.yRange, initialY),
                                value: Binding(get: { points[index].y }, set: { value in
                    var next = points
                    next[index].y = value
                    update(next, selecting: index)
                }), drafts: drafts, identifier: "effectCurve.level", step: step, labelWidth: 144)
            }
        } else {
            Button("Reset Invalid Curve") {
                values = values.filter { !$0.key.hasPrefix("curve.") }
                selection = 0
            }.accessibilityIdentifier("effectCurve.reset")
        }
    }

    private func initialPosition(_ index: Int, in points: [EnvelopePoint]) -> Double {
        guard let range = positionRange(at: index, in: points) else { return points[index].x }
        // A frequency endpoint has only one neighbour. Restore the first
        // or last position of the supplied curve if it still fits.
        if index == 0 || index == points.count - 1 {
            guard let factory = try? kind.read([:]) else { return points[index].x }
            let endpoint = factory.points[index == 0 ? 0 : factory.points.count - 1].x
            return min(range.upperBound, max(range.lowerBound, endpoint))
        }
        let a = points[index - 1].x, b = points[index + 1].x
        return min(range.upperBound, max(range.lowerBound, kind.logarithmic ? sqrt(a * b) : a + (b - a) / 2))
    }

    private var graphRange: some View {
        let floor = graphMinimum ?? kind.yRange.lowerBound
        let ceiling = graphMaximum ?? kind.yRange.upperBound
        let unit = kind == .noise ? "dBFS" : "dB"
        let low = EffectParameter("effectCurve.graphMin", "Minimum (\(unit))", kind.yRange.lowerBound...ceiling.nextDown, kind.yRange.lowerBound)
        let high = EffectParameter("effectCurve.graphMax", "Maximum (\(unit))", floor.nextUp...kind.yRange.upperBound, kind.yRange.upperBound)
        let targets = [low, high].flatMap { p in
            [ShortcutTarget(kind: "control", context: host.scope, name: p.id, action: "Focus", label: p.label),
             ShortcutTarget(kind: "control", context: host.scope, name: "processing.reset." + p.id,
                            action: "Activate", label: "Reset " + p.label)]
        }
        return DisclosureGroup("Graph range", isExpanded: $showRange) {
            ProcessingValue(parameter: low, value: Binding(get: { floor }, set: { values["graphMin"] = $0 }),
                            drafts: drafts, identifier: low.id, step: step, labelWidth: 144)
            ProcessingValue(parameter: high, value: Binding(get: { ceiling }, set: { values["graphMax"] = $0 }),
                            drafts: drafts, identifier: high.id, step: step, labelWidth: 144)
        }
        .revealShortcuts(targets, whenExpanded: $showRange)
        .onChange(of: drafts[step, low.id] != nil || drafts[step, high.id] != nil, initial: true) {
            if drafts[step, low.id] != nil || drafts[step, high.id] != nil { showRange = true }
        }
    }

    // Keep editable points between their neighbors so keyboard and drag edits preserve the
    // curve's order.
    private func positionRange(at index: Int, in points: [EnvelopePoint]) -> ClosedRange<Double>? {
        if !kind.logarithmic && (index == 0 || index == points.count - 1) { return nil }
        let low = index > 0 ? points[index - 1].x.nextUp : kind.xRange.lowerBound
        let high = index + 1 < points.count ? points[index + 1].x.nextDown : kind.xRange.upperBound
        return low <= high ? low...high : nil
    }

    private func update(_ points: [EnvelopePoint], selecting index: Int) {
        var next = values
        kind.write(points, to: &next)
        values = next
        selection = index
    }

    private func graph(_ curve: EffectCurve, selected: Int) -> some View {
        // Include the hearing range by default and expand for ultrasonic points.
        let points = curve.points
        let low = kind.logarithmic ? log(min(20, points[0].x)) : kind.xRange.lowerBound
        let high = kind.logarithmic ? log(max(20_000, points[points.count - 1].x)) : kind.xRange.upperBound
        let floor = graphMinimum ?? kind.yRange.lowerBound, ceiling = graphMaximum ?? kind.yRange.upperBound
        let span = ceiling - floor
        func location(_ point: EnvelopePoint, _ size: CGSize) -> CGPoint {
            let x = ((kind.logarithmic ? log(point.x) : point.x) - low) / (high - low)
            return CGPoint(x: 5 + x * (size.width - 10), y: 5 + (1 - (point.y - floor) / span) * (size.height - 10))
        }
        return GeometryReader { geometry in
            Canvas { context, size in
                var line = Path()
                line.move(to: location(points[0], size))
                for point in points.dropFirst() { line.addLine(to: location(point, size)) }
                context.stroke(line, with: .color(.accentColor), lineWidth: 2)
                for i in points.indices {
                    let center = location(points[i], size), radius = i == selected ? 4.5 : 3.0
                    let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(i == selected ? .primary : .accentColor))
                }
            }
            .clipped()
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let size = geometry.size
                guard valid, size.width > 10 && size.height > 10 else { return }
                var index = selected, next = points
                let fraction = min(1, max(0, (drag.location.x - 5) / (size.width - 10)))
                let axis = low + fraction * (high - low)
                let x = kind.logarithmic ? exp(axis) : axis
                let y = min(ceiling, max(floor, floor + span * (1 - (drag.location.y - 5) / (size.height - 10))))
                if !dragging {
                    dragging = true
                    let nearest = points.indices.min { a, b in
                        let p = location(points[a], size), q = location(points[b], size)
                        return hypot(p.x - drag.location.x, p.y - drag.location.y) < hypot(q.x - drag.location.x, q.y - drag.location.y)
                    } ?? selected
                    let p = location(points[nearest], size)
                    if hypot(p.x - drag.location.x, p.y - drag.location.y) > 10 && x > points[0].x && x < points[points.count - 1].x,
                       let upper = points.firstIndex(where: { $0.x >= x }), points[upper].x != x {
                        next.insert(EnvelopePoint(x, y), at: upper)
                        update(next, selecting: upper)
                        return
                    }
                    selection = nearest
                    return
                }
                index = min(selection, points.count - 1)
                if let range = positionRange(at: index, in: points) { next[index].x = min(range.upperBound, max(range.lowerBound, x)) }
                next[index].y = y
                update(next, selecting: index)
            }.onEnded { _ in dragging = false })
        }.frame(height: 100)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(kind.logarithmic ? "Frequency response curve" : "Effect curve")
            .accessibilityChartDescriptor(AudioSeriesDescriptor(title: kind.logarithmic ? "Frequency response curve" : "Effect curve",
                xLabel: kind.xLabel, yLabel: kind.yLabel, points: points))
    }
}
