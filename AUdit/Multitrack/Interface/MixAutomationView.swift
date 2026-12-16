import SwiftUI

/// Keep all pending points and routes in a local draft. Audition renders a
/// snapshot. Cancel drops it and Apply makes one undoable project change.
struct MixAutomationView: View {
    static let title = "Mix Automation"
    static let targets = Set([
        ("parameter", "Parameter"), ("bypass", "Bypass lane"), ("previous", "Previous Point"),
        ("next", "Next Point"), ("earlier", "Earlier by One Frame"), ("later", "Later by One Frame"),
        ("ramp", "Ramp to next point"), ("write", "Write Point"), ("remove", "Remove Point"),
        ("read", "Read Current Value"), ("play", "Play Draft"), ("stop", "Stop"),
        ("duck", "Duck Selection"), ("named", "Duck Named Ranges"), ("output", "Output"),
        ("send", "Send destination"), ("setSend", "Set Send"), ("removeSend", "Remove Send"),
        ("apply", "Apply"), ("cancel", "Cancel")
    ].map { ShortcutTarget(kind: "control", context: title, name: "automation." + $0.0, action: "Activate", label: $0.1) })
        .union(["frame": "Frame", "value": "Value", "fade": "Ramp frames", "level": "Send level (dB)"].map {
            ShortcutTarget(kind: "control", context: title, name: "automation." + $0.key, action: "Focus", label: $0.value)
        }).union([ShortcutTarget(kind: "control", context: title, name: "automation.points", action: "Activate", label: "Points")])

    let session: TimelineSession
    let track: TimelineTrack
    let close: () -> Void
    @State private var revision: UUID
    @State private var mix: TrackAutomation
    @State private var parameter = TrackAutomation.Parameter.gain
    @State private var selected: Set<Int>
    @State private var frame: String
    @State private var value = "-6"
    @State private var fade: String
    @State private var ramp = MixEnvelope.Ramp.linear
    @State private var send: UUID?
    @State private var level = "-12"
    @State private var status = ""

    init(session: TimelineSession, track: TimelineTrack, close: @escaping () -> Void) {
        self.session = session
        self.track = track
        self.close = close
        _revision = State(initialValue: session.revision)
        _mix = State(initialValue: track.automation ?? TrackAutomation())
        let selection = session.automationSelection(for: track)
        let point = track.automation?[selection.parameter].points.first { selection.frames.contains($0.frame) }
        _parameter = State(initialValue: selection.parameter)
        _selected = State(initialValue: selection.frames)
        _ramp = State(initialValue: point?.ramp ?? track.initialRamp)
        _frame = State(initialValue: String(point?.frame ?? session.position))
        if let point { _value = State(initialValue: SpectralSelectionSheet.frequencyText(point.value)) }
        _fade = State(initialValue: String(max(1, Int(session.rate * 0.1))))
        let first = track.automation?.sends.keys.min { $0.uuidString < $1.uuidString }
        _send = State(initialValue: first)
        let savedLevel = first.flatMap { track.automation?.sends[$0] }
        _level = State(initialValue: SpectralSelectionSheet.frequencyText(savedLevel ?? -12))
    }

    private var lane: MixEnvelope { mix[parameter] }
    private var index: Int? { lane.points.firstIndex { $0.frame == Int(frame) } }
    private var fallback: Double {
        switch parameter {
        case .pan: track.pan
        case .gain, .send: 0
        case .wet: 100
        }
    }
    private var current: Bool { revision == session.revision && session.editingAvailable && !track.locked }
    private var pointTime: Int? {
        if session.playing, session.previewingEdit { return session.transport.currentFrame }
        return Int(frame)
    }
    private var destinations: [TimelineTrack] {
        session.project.tracks.filter { $0.id != track.id && $0.automation?.destinations.isEmpty != false }
    }
    private var acceptsOutput: Bool {
        !session.project.tracks.contains { $0.automation?.destinations.contains(track.id) == true }
    }
    private func number(_ text: String) -> Double? { SpectralSelectionSheet.frequency(text) }
    private func report(_ text: String) { status = text; session.speech.speak(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(session.trackNames[track]).font(.headline).accessibilityAddTraits(.isHeader)
            HStack {
                Picker("Parameter", selection: $parameter) {
                    ForEach(TrackAutomation.Parameter.allCases, id: \.self) { Text($0.rawValue) }
                }.accessibilityIdentifier("automation.parameter")
                Toggle("Bypass lane", isOn: Binding(get: { lane.bypass }, set: { mix[parameter].bypass = $0 }))
                    .accessibilityIdentifier("automation.bypass")
            }
            HStack {
                Text(pointSummary).monospacedDigit().accessibilityLabel(pointSummary)
                Spacer()
                Picker("Points", selection: Binding(get: { selected.min() }, set: { target in
                    if let point = lane.points.first(where: { $0.frame == target }) { choose(point) }
                })) {
                    Text("Choose a point").tag(Int?.none)
                    ForEach(lane.points, id: \.frame) { point in
                        Text("\(point.frame) · \(point.value.formatted()) · \(point.ramp.rawValue)").tag(Optional(point.frame))
                    }
                }.frame(maxWidth: 212).disabled(lane.points.isEmpty).accessibilityIdentifier("automation.points")
            }
            HStack {
                Button("Previous Point") { navigate(-1) }.disabled(previous == nil).accessibilityIdentifier("automation.previous")
                Button("Next Point") { navigate(1) }.disabled(next == nil).accessibilityIdentifier("automation.next")
                Button("Earlier by One Frame") { move(-1) }.disabled(!canMove(-1)).accessibilityIdentifier("automation.earlier")
                Button("Later by One Frame") { move(1) }.disabled(!canMove(1)).accessibilityIdentifier("automation.later")
            }
            HStack {
                field("Frame", text: $frame, width: 106, id: "automation.frame")
                field("Value", text: $value, width: 78, id: "automation.value")
                Picker("Ramp to next point", selection: $ramp) {
                    ForEach(MixEnvelope.Ramp.allCases, id: \.self) { Text($0.rawValue) }
                }.accessibilityIdentifier("automation.ramp")
            }
            HStack {
                Button("Write Point") { write() }.accessibilityIdentifier("automation.write")
                Button("Remove Point") {
                    guard let index else { return }
                    selected.remove(lane.points[index].frame)
                    mix[parameter].points.remove(at: index)
                    report("Point removed.")
                }.disabled(index == nil).accessibilityIdentifier("automation.remove")
                Button("Read Current Value") { readValue() }.accessibilityIdentifier("automation.read")
                Spacer()
                Button("Play Draft") { preview() }.disabled(session.duration == 0).accessibilityIdentifier("automation.play")
                Button("Stop") { session.halt() }.disabled(!session.previewingEdit).accessibilityIdentifier("automation.stop")
            }
            Text("During playback, Write Point uses the audible frame. Replay the draft to hear new points.")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            HStack {
                field("Ramp frames", text: $fade, width: 96, id: "automation.fade")
                Button("Duck Selection") { duck([session.selection]) }.disabled(session.selection.isEmpty)
                    .accessibilityIdentifier("automation.duck")
                Button("Duck Named Ranges") { duck(session.project.namedRanges.map(\.frames)) }
                    .disabled(session.project.namedRanges.isEmpty).accessibilityIdentifier("automation.named")
            }.disabled(parameter != .gain)
            Divider()
            routing
            if !status.isEmpty { Text(status).font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction).accessibilityIdentifier("automation.cancel")
                Button("Apply") { apply() }.disabled(!current).accessibilityIdentifier("automation.apply")
            }
        }
        .padding(20).frame(width: 632)
        .shortcutScope(Self.title)
        .onChange(of: parameter) {
            status = ""
            selected = []
            ramp = track.initialRamp
            if let point = lane.points.first { choose(point) }
            else { value = parameter == .gain ? "-6" : SpectralSelectionSheet.frequencyText(fallback) }
        }
        .onDisappear { if session.previewingEdit { session.halt() } }
    }

    /// SwiftUI uses the prompt as a placeholder on macOS. Give each
    /// populated field its own persistent name and skip the redundant
    /// label when navigating the controls one at a time.
    @ViewBuilder private func field(_ label: String, text: Binding<String>, width: CGFloat, id: String) -> some View {
        Text(label).accessibilityHidden(true)
        TextField(label, text: text)
            .frame(width: width)
            .accessibilityLabel(label)
            .accessibilityIdentifier(id)
    }

    private var routing: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Output", selection: $mix.output) {
                Text("Master").tag(UUID?.none)
                ForEach(destinations) { Text(session.trackNames[$0]).tag(Optional($0.id)) }
            }.disabled(!acceptsOutput).accessibilityIdentifier("automation.output")
            HStack {
                Picker("Send destination", selection: $send) {
                    Text("Choose a track").tag(UUID?.none)
                    ForEach(destinations) { Text(session.trackNames[$0]).tag(Optional($0.id)) }
                }.accessibilityIdentifier("automation.send")
            }.disabled(!acceptsOutput)
            HStack {
                field("Send level (dB)", text: $level, width: 65, id: "automation.level")
                Button("Set Send") {
                    guard let send, send != mix.output, let db = number(level), (-96...24).contains(db) else {
                        report("Choose a separate send destination and enter −96 to 24 dB.")
                        return
                    }
                    mix.sends[send] = db
                }.disabled(send == nil).accessibilityIdentifier("automation.setSend")
                Button("Remove Send") {
                    if let send { mix.sends.removeValue(forKey: send) }
                }.disabled(send.flatMap { mix.sends[$0] } == nil).accessibilityIdentifier("automation.removeSend")
            }.disabled(!acceptsOutput)
            .onChange(of: send) {
                level = SpectralSelectionSheet.frequencyText(send.flatMap { mix.sends[$0] } ?? -12)
            }
            let names = destinations.compactMap { item in mix.sends[item.id].map { session.trackNames[item] + " " + $0.formatted() + " dB" } }
            Text(!acceptsOutput ? "This track is a bus and feeds the master." :
                 names.isEmpty ? "No sends" : "Post-fader sends · " + names.joined(separator: ", "))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var previous: MixEnvelope.Point? {
        lane.points.last { $0.frame < (Int(frame) ?? 0) }
    }
    private var next: MixEnvelope.Point? {
        lane.points.first { $0.frame > (Int(frame) ?? -1) }
    }
    private var pointSummary: String {
        if let index {
            let point = lane.points[index]
            return "Point " + String(index + 1) + " of " + String(lane.points.count) +
                " · Frame " + String(point.frame) + " · " + point.value.formatted() + " · " + point.ramp.rawValue
        }
        return String(lane.points.count) + " points · Value range " + parameter.bounds.lowerBound.formatted() +
            " to " + parameter.bounds.upperBound.formatted()
    }

    private func choose(_ point: MixEnvelope.Point) {
        selected = [point.frame]
        frame = String(point.frame)
        value = SpectralSelectionSheet.frequencyText(point.value)
        ramp = point.ramp
        report(pointSummary)
    }
    private func navigate(_ delta: Int) {
        if let point = delta < 0 ? previous : next { choose(point) }
    }
    private func canMove(_ delta: Int) -> Bool {
        guard let index else { return false }
        let (destination, overflow) = lane.points[index].frame.addingReportingOverflow(delta)
        return !overflow && (0...session.duration).contains(destination) && !lane.points.contains { $0.frame == destination }
    }
    private func move(_ delta: Int) {
        guard canMove(delta), let index else { return }
        let original = lane.points[index].frame
        do {
            try mix[parameter].move(original, to: original + delta)
            choose(lane.points[index])
        } catch { report(error.localizedDescription) }
    }

    private func write() {
        guard let time = pointTime, (0...session.duration).contains(time),
              let amount = number(value), parameter.bounds.contains(amount) else {
            report("Enter a project frame and a value inside the parameter range.")
            return
        }
        let point = MixEnvelope.Point(frame: time, value: amount, ramp: ramp)
        mix[parameter].set(point)
        choose(point)
    }

    private func readValue() {
        guard let time = pointTime, (0...session.duration).contains(time) else { report("Enter a project frame."); return }
        report(parameter.rawValue + " " + lane.value(time, fallback: fallback).formatted() + " at frame " + String(time))
    }

    private func duck(_ ranges: [Range<Int>]) {
        guard let db = number(value), let count = Int(fade), count > 0, (-96..<0).contains(db) else {
            report("Enter a negative gain and a positive ramp length.")
            return
        }
        do {
            try mix.gain.duck(ranges, by: db, fade: count, duration: session.duration)
            report(String(lane.points.count) + " gain points. Use Previous Point or Next Point to adjust them.")
        } catch { report(error.localizedDescription) }
    }

    private func candidate() throws -> TimelineProject {
        var project = session.project
        guard current, let index = project.tracks.firstIndex(where: { $0.id == track.id }) else {
            throw TimelineFailure.invalid("The project changed. Reopen Mix Automation.")
        }
        project.tracks[index].automation = mix == TrackAutomation() ? nil : mix
        try project.validateRouting()
        return project
    }

    private func preview() {
        do {
            let project = try candidate()
            let start = session.selection.isEmpty ? session.position : session.selection.lowerBound
            session.play(1, from: start, purpose: .browserAudition(project))
        } catch { report(error.localizedDescription) }
    }

    private func apply() {
        do {
            let project = try candidate()
            if session.commit(project, action: "Mix Automation") {
                session.panels.pointSelection[track.id] = AutomationSelection(parameter: parameter, frames: selected)
                if session.panels.envelopes.contains(track.id), let time = selected.min(), !session.visibleRange.contains(time) {
                    session.centreOverview(on: time)
                }
                close()
            }
            else { report(session.errorMessage ?? "Could not save automation.") }
        } catch { report(error.localizedDescription) }
    }
}
