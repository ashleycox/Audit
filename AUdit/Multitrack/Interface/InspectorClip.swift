import SwiftUI

struct InspectorClip: View {
    let session: TimelineSession
    let track: TimelineTrack
    let clip: TimelineRegion

    var body: some View {
        Text(clip.name).font(.headline).accessibilityAddTraits(.isHeader)
        LabeledContent("Track", value: session.trackNames[track])
        Button("Pin Track") { session.panels.pin = .track(track.id) }.accessibilityIdentifier("inspector.parent")
        Group {
            frame(.start)
            frame(.lower)
            frame(.upper)
            InspectorField("Gain (dB)", "clipGain", value: InspectorField.number(clip.gainDB),
                           invalid: "Enter a gain from −96 to +24 dB.") { text in
                guard let value = InspectorField.parse(text, range: TimelineRegion.gainRange) else { return false }
                var changed = clip
                changed.gainDB = value
                return apply(changed)
            }
            frame(.fadeIn)
            curve("Fade in curve", "inShape", \.fadeInShape)
            frame(.fadeOut)
            curve("Fade out curve", "outShape", \.fadeOutShape)
            Picker("Overlap", selection: Binding(get: { clip.overlapBehaviour.flatMap(ClipOverlap.init(rawValue:)) ?? .mix },
                                                 set: { value in
                var changed = clip
                changed.overlapBehaviour = value == .mix ? nil : value.rawValue
                _ = apply(changed)
            })) {
                ForEach(ClipOverlap.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
            }.accessibilityIdentifier("inspector.overlap")
            Button("Clip Settings…") { session.trackDialog = .clipSettings(track: track.id, region: clip) }
                .accessibilityIdentifier("inspector.clip")
        }
        .disabled(!session.editingAvailable || session.captureStarting || track.locked || session.project.assets[clip.asset] == nil)
    }

    private func apply(_ changed: TimelineRegion) -> Bool {
        !session.captureStarting && session.applyClipEdit(changed, replacing: clip, on: track.id)
    }

    private func curve(_ title: String, _ id: String, _ key: WritableKeyPath<TimelineRegion, ClipFadeShape?>) -> some View {
        Picker(title, selection: Binding(get: { clip[keyPath: key] ?? .linear }, set: { value in
            var changed = clip
            changed[keyPath: key] = value == .linear ? nil : value
            _ = apply(changed)
        })) {
            Text("Linear amplitude").tag(ClipFadeShape.linear)
            Text("Linear decibels").tag(ClipFadeShape.logarithmic)
            Text("Equal power").tag(ClipFadeShape.equalPower)
        }.accessibilityIdentifier("inspector." + id)
    }

    private enum Field: String {
        case start, lower, upper, fadeIn, fadeOut

        var title: String {
            switch self {
            case .start: "Position"
            case .lower: "Source start"
            case .upper: "Source finish"
            case .fadeIn: "Fade in"
            case .fadeOut: "Fade out"
            }
        }
    }

    private func frame(_ field: Field) -> some View {
        let value = switch field {
        case .start: clip.start
        case .lower: clip.source.lowerBound
        case .upper: clip.source.upperBound
        case .fadeIn: clip.fadeIn
        case .fadeOut: clip.fadeOut
        }
        let message = field == .start ? "Check the position, linked tracks and overlaps." :
            "Check the source range and fade lengths."
        return InspectorField(field.title + " (frames)", "clip." + field.rawValue, value: String(value), invalid: message) { text in
            guard let limit = session.project.assets[clip.asset]?.frameCount,
                  let position = FramePosition(value, rate: session.rate,
                    clock: field == .start ? session.project.programmeClock : nil).parse(text) else { return false }
            if field == .start {
                return session.positionInspectedClip(clip, on: track.id, at: position)
            }
            guard let changed = clip.editing(start: clip.start,
                lower: field == .lower ? position : clip.source.lowerBound,
                upper: field == .upper ? position : clip.source.upperBound,
                fadeIn: field == .fadeIn ? position : clip.fadeIn,
                fadeOut: field == .fadeOut ? position : clip.fadeOut,
                gainDB: clip.gainDB, mediaFrames: limit) else { return false }
            return apply(changed)
        }
    }
}
