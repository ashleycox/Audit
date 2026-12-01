import SwiftUI

struct EffectCurveEditor: View {
    let kind: EffectEnvelope
    @Binding var values: [String: Double]
    var body: some View {
        if kind == .spectrum && values["dynamicSpectrum"] == 1 {
            SpectrumKeyframeEditor(values: $values)
        } else { CurvePointEditor(kind: kind, values: $values) }
    }
}

struct CurvePointEditor: View {
    let kind: EffectEnvelope
    @Binding var values: [String: Double]
    @State private var selection = 0
    @State private var dragging = false
    private var graphMinimum: Double? {
        guard let value = values["graphMin"], kind.yRange.contains(value), value < (values["graphMax"] ?? kind.yRange.upperBound) else { return nil }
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
                graph(curve, selected: index)
                if kind.logarithmic {
                    DisclosureGroup("Graph range") {
                        HStack {
                            LabeledContent("Minimum (dB)") {
                                TextField("Minimum displayed level", value: Binding(get: { graphMinimum ?? kind.yRange.lowerBound },
                                    set: { value in
                                        if kind.yRange.contains(value), value < (graphMaximum ?? kind.yRange.upperBound) { values["graphMin"] = value }
                                    }), format: .number).accessibilityIdentifier("effectCurve.graphMin")
                            }
                            LabeledContent("Maximum (dB)") {
                                TextField("Maximum displayed level", value: Binding(get: { graphMaximum ?? kind.yRange.upperBound },
                                    set: { value in
                                        if kind.yRange.contains(value), value > (graphMinimum ?? kind.yRange.lowerBound) { values["graphMax"] = value }
                                    }), format: .number).accessibilityIdentifier("effectCurve.graphMax")
                            }
                        }
                    }
                }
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
                Grid(alignment: .leading) {
                    GridRow {
                        Text(kind.xLabel)
                        TextField(kind.xLabel, value: Binding(get: { points[index].x }, set: { x in
                            guard let range, range.contains(x) else { return }
                            var next = points
                            next[index].x = x
                            update(next, selecting: index)
                        }), format: .number.precision(.fractionLength(0...8)))
                        .disabled(range == nil).accessibilityIdentifier("effectCurve.position")
                    }
                    GridRow {
                        Text(kind.yLabel)
                        TextField(kind.yLabel, value: Binding(get: { points[index].y }, set: { y in
                            guard kind.yRange.contains(y) else { return }
                            var next = points
                            next[index].y = y
                            update(next, selecting: index)
                        }), format: .number.precision(.fractionLength(0...8)))
                        .accessibilityIdentifier("effectCurve.level")
                    }
                }
            }
        } else {
            Button("Reset Invalid Curve") {
                values = values.filter { !$0.key.hasPrefix("curve.") }
                selection = 0
            }.accessibilityIdentifier("effectCurve.reset")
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
                guard size.width > 10 && size.height > 10 else { return }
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
