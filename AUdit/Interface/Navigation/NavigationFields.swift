import SwiftUI

struct NavigationFields: View {
    static let rangeBoundsShortcutTargets: Set<ShortcutTarget> = Set([
        ("namedRange.start", "Range start", "Focus"), ("namedRange.finish", "Range finish", "Focus"),
        ("namedRange.cancelBounds", "Cancel", "Activate"), ("namedRange.applyBounds", "Apply", "Activate"),
        ("namedRange.units", "Units", "Activate")
    ].map { ShortcutTarget(kind: "control", context: "Set Range Bounds", name: $0.0, action: $0.2, label: $0.1) })

    enum Entry {
        case position(Int, (Int) -> Void)
        case selection(Range<Int>, (Range<Int>) -> Void)
        case namedRange(Range<Int>, (Range<Int>) -> Void)
        case preview(Range<Int>, usesFrames: Bool, save: (Range<Int>) -> Void)
        case zoom(Double, (Double) -> Void)
        case cue(frame: Int, name: String, occupied: Set<Int>, save: (Int, String) -> Void)
    }

    let rate: Double
    let frameCount: Int
    let entry: Entry
    let onClose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var cueName = ""
    @State private var start: String
    @State private var finish = ""
    @State private var usesFrames = true
    private enum Field: Hashable { case position, name }
    @FocusState private var focused: Field?
    @AccessibilityFocusState private var markerNameFocused: Bool
    private let focusMarkerName: Bool

    init(rate: Double, frameCount: Int, entry: Entry, focusMarkerName: Bool = false, onClose: (() -> Void)? = nil) {
        self.rate = rate
        self.frameCount = frameCount
        self.entry = entry
        self.focusMarkerName = focusMarkerName
        self.onClose = onClose
        switch entry {
        case .position(let value, _):
            _start = State(initialValue: String(value))
        case .selection(let range, _), .namedRange(let range, _):
            _start = State(initialValue: String(range.lowerBound))
            _finish = State(initialValue: String(range.upperBound))
        case .preview(let range, let frames, _):
            _usesFrames = State(initialValue: frames)
            _start = State(initialValue: frames ? String(range.lowerBound) : Self.seconds(range.lowerBound, rate: rate))
            _finish = State(initialValue: frames ? String(range.upperBound) : Self.seconds(range.upperBound, rate: rate))
        case .zoom(let seconds, _):
            _start = State(initialValue: seconds.formatted(.number.grouping(.never).precision(.fractionLength(0...9))))
            _usesFrames = State(initialValue: false)
        case .cue(let value, let name, _, _):
            _start = State(initialValue: String(value))
            _cueName = State(initialValue: name)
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

    private static func seconds(_ frame: Int, rate: Double) -> String {
        (Double(frame) / rate).formatted(.number.grouping(.never).precision(.fractionLength(0...9)))
    }

    private func number(_ text: String) -> Double? {
        try? Double(text, format: .number.grouping(.never), lenient: false)
    }

    // Convert the displayed unit to a whole frame and reject positions outside the document
    // before dispatch.
    private func frame(_ text: String) -> Int? {
        let value: Int?
        if usesFrames { value = Int(text) }
        else { value = number(text).flatMap { $0 >= 0 ? Int(exactly: ($0 * rate).rounded()) : nil } }
        guard let value, (0...frameCount).contains(value) else { return nil }
        return value
    }

    private var submit: (() -> Void)? {
        switch entry {
        case .zoom(_, let action):
            guard let seconds = number(start), seconds.isFinite, seconds > 0 else { return nil }
            return { action(seconds) }
        case .position(_, let action):
            guard let position = frame(start) else { return nil }
            return { action(position) }
        case .selection(_, let action):
            guard let lower = frame(start), let upper = frame(finish), lower <= upper else { return nil }
            return { action(lower..<upper) }
        case .preview(_, _, let action), .namedRange(_, let action):
            guard let lower = frame(start), let upper = frame(finish), lower < upper else { return nil }
            return { action(lower..<upper) }
        case .cue(let original, _, let occupied, let action):
            guard let position = frame(start), position == original || !occupied.contains(position) else { return nil }
            return { action(position, cueName) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            Form {
                if case .zoom = entry {
                    TextField(startLabel, text: $start).focused($focused, equals: .position)
                } else {
                    let units = Picker("Units", selection: $usesFrames) {
                        Text("Sample frames").tag(true)
                        Text("Seconds").tag(false)
                    }.onChange(of: usesFrames) { old, _ in
                        // Keep incomplete drafts when changing units. Converting only valid
                        // numbers lets the user finish editing their input.
                        @MainActor func convert(_ text: String) -> String {
                            guard let value = number(text), value.isFinite else { return text }
                            return old ? (value / rate).formatted(.number.grouping(.never).precision(.fractionLength(0...9))) :
                                (value * rate).rounded().formatted(.number.grouping(.never).precision(.fractionLength(0)))
                        }
                        start = convert(start)
                        finish = convert(finish)
                    }
                    let startField = TextField(startLabel, text: $start).focused($focused, equals: .position)
                    if settingNamedRangeBounds {
                        units.accessibilityIdentifier("namedRange.units")
                        startField.accessibilityIdentifier("namedRange.start")
                        TextField("Range finish", text: $finish).accessibilityIdentifier("namedRange.finish")
                    } else {
                        units
                        startField
                    }
                    if case .selection = entry { TextField("Selection finish", text: $finish) }
                    if case .preview = entry {
                        TextField("Preview finish", text: $finish)
                            .helpTag("Enter the first frame outside the preview range.")
                    }
                    if case .cue = entry {
                        TextField("Marker name", text: $cueName).accessibilityIdentifier("Cue name").focused($focused, equals: .name)
                            .accessibilityFocused($markerNameFocused)
                    }
                }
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
        }.padding(20).frame(width: 360).shortcutScope(shortcutScopeName).onAppear {
            focused = focusMarkerName ? .name : .position
            if focusMarkerName { markerNameFocused = true }
        }
    }

    private func close() {
        if let onClose { onClose() }
        else { dismiss() }
    }
}
