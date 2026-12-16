import SwiftUI

struct NavigationFields: View {
    static let rangeBoundsShortcutTargets: Set<ShortcutTarget> = Set([
        ("namedRange.start", "Range start", "Focus"), ("namedRange.finish", "Range finish", "Focus"),
        ("namedRange.cancelBounds", "Cancel", "Activate"), ("namedRange.applyBounds", "Apply", "Activate"),
        ("namedRange.units", "Units", "Activate")
    ].map { ShortcutTarget(kind: "control", context: "Set Range Bounds", name: $0.0, action: $0.2, label: $0.1) })
    .union(["Go to Position", "Set Selection", "Set Range Bounds", "Set Preview Range", "Add or Move Cue", ClipInspector.scope].map {
        ShortcutTarget(kind: "control", context: $0, name: "timeEntry.conversion", action: "Activate", label: "Converted positions")
    })

    enum Entry {
        case position(Int, (Int) -> Void)
        case selection(Range<Int>, (Range<Int>) -> Void)
        case namedRange(Range<Int>, (Range<Int>) -> Void)
        case preview(Range<Int>, usesFrames: Bool, save: (Range<Int>) -> Void)
        case zoom(Double, pixels: Int, anchor: Int, amplitude: Double, (Double) -> Void)
        case cue(frame: Int, name: String, occupied: Set<Int>, save: (Int, String) -> Void)
    }

    let rate: Double
    let frameCount: Int
    let entry: Entry
    let onClose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var cueName = ""
    @State private var lower: FramePosition
    @State private var upper: FramePosition
    @State private var zoom = ""
    @State private var density = ""
    @State private var showsConversion = false
    let origin: String
    private var start: Binding<String> { Binding(get: { lower.text }, set: { lower.edit($0) }) }
    private var finish: Binding<String> { Binding(get: { upper.text }, set: { upper.edit($0) }) }
    private enum Field: Hashable { case position, name }
    @FocusState private var focused: Field?
    @AccessibilityFocusState private var markerNameFocused: Bool
    private let focusMarkerName: Bool

    init(rate: Double, frameCount: Int, origin: String = "Audio", clock: ProgrammeTimecode? = nil, entry: Entry, focusMarkerName: Bool = false, onClose: (() -> Void)? = nil) {
        self.rate = rate
        self.frameCount = frameCount
        self.entry = entry
        self.focusMarkerName = focusMarkerName
        self.onClose = onClose
        self.origin = origin
        let first: Int
        var last = 0
        var units = FramePosition.Unit.frames
        switch entry {
        case .position(let value, _): first = value
        case .selection(let range, _), .namedRange(let range, _):
            first = range.lowerBound
            last = range.upperBound
        case .preview(let range, let frames, _):
            units = frames ? .frames : .seconds
            first = range.lowerBound
            last = range.upperBound
        case .zoom(let seconds, let pixels, _, _, _):
            first = 0
            _zoom = State(initialValue: Self.precise(seconds))
            _density = State(initialValue: Self.precise(seconds * rate / Double(max(1, pixels))))
        case .cue(let frame, let name, _, _):
            first = frame
            _cueName = State(initialValue: name)
        }
        _lower = State(initialValue: FramePosition(first, rate: rate, clock: clock, unit: units))
        _upper = State(initialValue: FramePosition(last, rate: rate, clock: clock, unit: units))
    }

    private var rangeEntry: Bool {
        switch entry {
        case .selection, .namedRange, .preview: true
        default: false
        }
    }

    private var title: String {
        switch entry {
        case .position: "Go to Position"
        case .selection: "Set Selection"
        case .namedRange: "Set Range Bounds"
        case .preview: "Set Preview Range"
        case .zoom: "Specify Zoom"
        case .cue: "Add or Move Marker"
        }
    }

    private var shortcutScopeName: String {
        if case .cue = entry { return "Add or Move Cue" }
        return title
    }

    private var submitTitle: String {
        if case .position = entry { return "Go" }
        return "Apply"
    }

    private var settingNamedRangeBounds: Bool {
        if case .namedRange = entry { return true }
        return false
    }

    private var startLabel: String {
        switch entry {
        case .selection: "Selection start"
        case .namedRange: "Range start"
        case .preview: "Preview start"
        case .zoom: "Visible seconds"
        default: "Position"
        }
    }

    private func frame(_ position: FramePosition) -> Int? {
        guard let value = position.exact, value >= 0, value <= frameCount else { return nil }
        return value
    }

    private var unitPicker: some View {
        Picker("Units", selection: Binding(get: { lower.unit }, set: { unit in
            lower.convert(to: unit)
            upper.convert(to: unit)
        })) {
            ForEach(FramePosition.Unit.allCases.filter { lower.clock != nil || $0 != .picture }, id: \.self) { unit in
                Text(unit.rawValue).tag(unit)
            }
        }
        .disabled(lower.exact == nil || rangeEntry && upper.exact == nil)
    }

    private var instructions: String {
        var terms = [origin + " start is frame 0", rate.formatted() + " Hz"]
        if rangeEntry { terms.append("Finish is the first frame outside the range") }
        if let clock = lower.clock {
            terms.append("Timecode starts at " + clock.rate.string(clock.origin) + " at " + clock.rate.rawValue + " fps")
        }
        return terms.joined(separator: ". ") + "."
    }

    private var conversion: String {
        let fields = rangeEntry ? [lower, upper] : [lower]
        return fields.map { field in
            guard let value = frame(field) else { return "Out of range or incomplete" }
            var terms = ["Frame " + String(value), field.display(value, in: .time)]
            if field.clock != nil { terms.append(field.display(value, in: .picture)) }
            return terms.joined(separator: " · ")
        }.joined(separator: "\n")
    }

    private var submit: (() -> Void)? {
        switch entry {
        case .zoom(_, _, _, _, let action):
            guard let seconds = try? Double(zoom, format: .number.grouping(.never), lenient: false), seconds.isFinite, seconds > 0 else { return nil }
            return { action(seconds) }
        case .position(_, let action):
            guard let position = frame(self.lower) else { return nil }
            return { action(position) }
        case .selection(_, let action):
            guard let lower = frame(self.lower), let upper = frame(self.upper), lower <= upper else { return nil }
            return { action(lower..<upper) }
        case .preview(_, _, let action), .namedRange(_, let action):
            guard let lower = frame(self.lower), let upper = frame(self.upper), lower < upper else { return nil }
            return { action(lower..<upper) }
        case .cue(let original, _, let occupied, let action):
            guard let position = frame(self.lower), position == original || !occupied.contains(position) else { return nil }
            return { action(position, cueName) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            Form {
                if case .zoom(_, let pixels, _, _, _) = entry {
                    // Preserve the user's active field verbatim. Derive the
                    // other unit without introducing a second rounding pass.
                    TextField(startLabel, text: zoomBinding($zoom, other: $density, factor: rate / Double(pixels)))
                        .focused($focused, equals: .position)
                    TextField("Frames per pixel", text: zoomBinding($density, other: $zoom, factor: Double(pixels) / rate))
                        .accessibilityIdentifier("waveform.zoom.density")
                } else {
                    let units = unitPicker
                    let startField = TextField(startLabel, text: start).focused($focused, equals: .position)
                    if settingNamedRangeBounds {
                        units.accessibilityIdentifier("namedRange.units")
                        startField.accessibilityIdentifier("namedRange.start")
                        TextField("Range finish", text: finish).accessibilityIdentifier("namedRange.finish")
                    } else {
                        units
                        startField
                    }
                    if case .selection = entry { TextField("Selection finish", text: finish) }
                    if case .preview = entry {
                        TextField("Preview finish", text: finish)
                            .helpTag("Enter the first frame outside the preview range.")
                    }
                    if case .cue = entry {
                        TextField("Marker name", text: $cueName).accessibilityIdentifier("Cue name").focused($focused, equals: .name)
                            .accessibilityFocused($markerNameFocused)
                    }
                }
            }
            if case .zoom(_, let pixels, let anchor, let scale, _) = entry {
                Text("Width \(pixels) pixels · Anchor frame \(anchor)\nAmplitude scale \(scale.formatted())×")
                    .foregroundStyle(.secondary).monospacedDigit()
                if submit == nil {
                    Text("Enter a positive duration or frame density.").foregroundStyle(.red)
                } else if let seconds = try? Double(zoom, format: .number.grouping(.never), lenient: false),
                          seconds * rate > Double(frameCount) || seconds * rate < 1 {
                    Text("The view fits between one frame and the full recording.").foregroundStyle(.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(instructions).foregroundStyle(.secondary)
                    Text("Use + or − to offset the original value. Enter time as hours:minutes:seconds.").foregroundStyle(.secondary)
                    if submit == nil {
                        Text(problem).foregroundStyle(.red)
                    }
                    DisclosureGroup("Converted positions", isExpanded: $showsConversion) {
                        Text(conversion).monospacedDigit().textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.accessibilityIdentifier("timeEntry.conversion")
                }.font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                let cancel = Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                let apply = Button(submitTitle) {
                    guard let submit else { return }
                    submit()
                    close()
                }.disabled(submit == nil).keyboardShortcut(.defaultAction)
                if settingNamedRangeBounds {
                    cancel.accessibilityIdentifier("namedRange.cancelBounds")
                    apply.accessibilityIdentifier("namedRange.applyBounds")
                } else {
                    cancel
                    apply
                }
            }
        }.padding(20).frame(width: 430).shortcutScope(shortcutScopeName).onAppear {
            focused = focusMarkerName ? .name : .position
            if focusMarkerName { markerNameFocused = true }
        }
    }

    private static func precise(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...12)))
    }

    private func zoomBinding(_ active: Binding<String>, other: Binding<String>, factor: Double) -> Binding<String> {
        Binding(get: { active.wrappedValue }, set: { text in
            active.wrappedValue = text
            if let value = try? Double(text, format: .number.grouping(.never), lenient: false),
               value.isFinite, value > 0, (value * factor).isFinite {
                other.wrappedValue = Self.precise(value * factor)
            } else { other.wrappedValue = "" }
        })
    }

    private var problem: String {
        if case .cue(let original, _, let occupied, _) = entry, let position = frame(lower),
           position != original, occupied.contains(position) { return "There’s already a marker at this position." }
        if rangeEntry, let first = frame(lower), let last = frame(upper), first >= last {
            return first == last ? "The range needs at least one frame." : "Finish is before the start."
        }
        return "Enter a position from frame 0 to " + frameCount.formatted() + "."
    }

    private func close() {
        if let onClose { onClose() }
        else { dismiss() }
    }
}
