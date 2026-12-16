import SwiftUI

struct SpectrumKeyframeEditor: View {
    @Binding var values: [String: Double]
    let drafts: ProcessingDrafts
    let host: ParameterHost
    let step: UUID?
    private var selection: Int {
        get { drafts.selected(step, "spectrumKeyframe.point") }
        nonmutating set {
            if newValue != selection { drafts.select(0, in: step, "effectCurve.point") }
            drafts.select(newValue, in: step, "spectrumKeyframe.point")
        }
    }

    var body: some View {
        if let frames = try? SpectrumKeyframe.read(values) {
            let index = min(selection, frames.count - 1)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("Filter keyframe", selection: Binding(get: { index }, set: { selection = $0 })) {
                        ForEach(frames.indices, id: \.self) { Text("\($0 + 1) of \(frames.count)").tag($0) }
                    }.accessibilityIdentifier("spectrumKeyframe.point")
                    Button("Add Keyframe") {
                        let i = min(index, frames.count - 2), a = frames[i], b = frames[i + 1]
                        let middle = a.position + (b.position - a.position) / 2
                        guard middle > a.position && middle < b.position else { return }
                        let bins = Set(a.curve.points.map(\.x) + b.curve.points.map(\.x)).sorted()
                        let shape = bins.map { EnvelopePoint($0, (a.curve.value(at: $0) + b.curve.value(at: $0)) / 2) }
                        var next = frames
                        next.insert(.init(position: middle, curve: EffectCurve(points: shape, logarithmic: true)), at: i + 1)
                        store(next, at: i + 1)
                    }.accessibilityIdentifier("spectrumKeyframe.add")
                    Button("Remove Keyframe") {
                        var next = frames
                        next.remove(at: index)
                        store(next, at: index - 1)
                    }.disabled(index == 0 || index == frames.count - 1).accessibilityIdentifier("spectrumKeyframe.remove")
                }
                .disabled(!drafts.validCurve(step))
                let fixed = index == 0 || index == frames.count - 1
                let time = frames[index].position
                let a = fixed ? time : frames[index - 1].position
                let b = fixed ? time : frames[index + 1].position
                let range = fixed ? time...time : a.nextUp...b.nextDown
                let initial = max(range.lowerBound, min(range.upperBound, a + (b - a) / 2))
                ProcessingValue(parameter: .init("spectrumKeyframe.time", "Keyframe position (%)", range, initial),
                                value: Binding(get: { time }, set: { position in
                    guard !fixed, range.contains(position) else { return }
                    var next = frames
                    next[index].position = position
                    store(next, at: index)
                }), drafts: drafts, identifier: "spectrumKeyframe.time", step: step, labelWidth: 144)
                .disabled(fixed)
                CurvePointEditor(kind: .spectrum, values: Binding(get: {
                    var points = values.filter { $0.key == "graphMin" || $0.key == "graphMax" }
                    EffectEnvelope.spectrum.write(frames[index].curve.points, to: &points)
                    return points
                }, set: { edited in
                    guard let curve = try? EffectEnvelope.spectrum.read(edited) else { return }
                    values["graphMin"] = edited["graphMin"]; values["graphMax"] = edited["graphMax"]
                    var next = frames
                    next[index].curve = curve
                    store(next, at: index)
                }), drafts: drafts, host: host, step: step).id(index)
            }
        } else {
            Button("Reset Invalid Keyframes") { values = values.filter { !$0.key.hasPrefix("keyframe.") }; selection = 0 }
        }
    }

    // Update the numeric dictionary in the representation shared by the renderer and
    // presets, then choose a valid row for the edited list.
    private func store(_ frames: [SpectrumKeyframe], at index: Int) {
        var next = values
        SpectrumKeyframe.write(frames, to: &next)
        values = next
        selection = index
    }
}
