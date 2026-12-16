import SwiftUI

struct TakeLaneView: View {
    let session: TimelineSession
    let destination: UUID
    let close: @MainActor () -> Void
    @State private var selected: UUID?
    @State private var first: String
    @State private var last: String
    @State private var fade = "10"
    @State private var linked = true
    @State private var loop = false
    @State private var context = false
    @State private var result = ""
    @State private var held = false
    @State private var lastComp: UUID?
    @FocusState private var focused: Bool

    init(session: TimelineSession, destination: UUID, close: @escaping @MainActor () -> Void) {
        self.session = session
        self.destination = destination
        self.close = close
        _loop = State(initialValue: AuditionContext(.takes, session.defaults).loop)
        let takes = session.project.takes(for: destination)
        let lane = takes.first(where: { session.selectedTracks.contains($0.id) }) ?? takes.last
        _selected = State(initialValue: lane?.id)
        let selection = session.selection
        let start = selection.isEmpty ? lane?.regions.map(\.start).min() ?? 0 : selection.lowerBound
        let end = selection.isEmpty ? lane?.duration ?? 0 : selection.upperBound
        _first = State(initialValue: String(start))
        _last = State(initialValue: String(end))
    }

    private var lanes: [TimelineTrack] { session.project.takes(for: destination) }
    private var comp: TimelineTrack? { session.project.tracks.first { $0.id == destination } }
    private var lane: TimelineTrack? { lanes.first { $0.id == selected } }
    private var multi: Bool {
        guard let pass = lane?.takeLane?.pass else { return false }
        return session.project.tracks.contains { $0.id != selected && $0.takeLane?.pass == pass }
    }
    private var range: Range<Int>? {
        guard let a = Int(first), let b = Int(last), a >= 0, b > a, b <= session.duration else { return nil }
        return a..<b
    }

    private var proposal: Result<TimelineProject.Comp, Error> {
        Result {
            guard let selected, let range else { throw TimelineFailure.invalid("Enter a start and finish within the project.") }
            guard let ms = try? Double(fade, format: .number, lenient: false), (0...5000).contains(ms) else {
                throw TimelineFailure.invalid("Enter a crossfade between 0 and 5,000 ms.")
            }
            return try session.project.comping(selected, within: range, fade: Int((ms * session.rate / 1000).rounded()),
                                                linked: linked && multi)
        }
    }

    private var mayListen: Bool {
        session.editingAvailable && !session.captureStarting && comp != nil && range != nil
    }
    private var mayUndo: Bool {
        session.editingAvailable && !session.captureStarting && lastComp == session.revision &&
            session.undoManager?.canUndo == true && session.undoManager?.undoActionName == "Use Take Passage"
    }
    private var decisions: TakeDecisions? { comp.map { TakeDecisions(comp: $0, lanes: lanes) } }

    var body: some View {
        let decision = decisions
        let candidate = proposal
        let edit = try? candidate.get()
        VStack(alignment: .leading, spacing: 10) {
            Text("Takes and Comping").font(.title2.bold())
            if let comp, let decision {
                TakeStrip(track: comp, name: session.trackNames[comp], duration: session.duration, range: range, comp: true, decisions: decision)
                    .padding(.horizontal, 7)
                Text(decision.summary(at: range?.lowerBound ?? session.position)).font(.callout).monospacedDigit()
            }
            List(lanes, selection: Binding(get: { selected }, set: { id in
                stop()
                selected = id
                result = ""
            })) { track in
                TakeStrip(track: track, name: session.trackNames[track], duration: session.duration, range: range, comp: false, decisions: decision).tag(track.id)
            }
            .frame(minHeight: 156, idealHeight: 208, maxHeight: 360)
            .listStyle(.bordered).focused($focused)
            .accessibilityLabel("Take lanes").shortcutField("takes.lanes")
            HStack {
                Button("Previous Take") { compare(-1) }.disabled(!mayListen || neighbour(-1) == nil)
                    .accessibilityIdentifier("takes.previous")
                Button("Next Take") { compare(1) }.disabled(!mayListen || neighbour(1) == nil)
                    .accessibilityIdentifier("takes.next")
                TakeCompareButton(held: held) { value in
                    guard mayListen, value != held else { return }
                    held = value
                    audition(proposed: !value, plan: nil, comparing: true)
                }.fixedSize().disabled(!mayListen || lane == nil)
                Spacer()
                Button("Undo Passage") { undo() }.accessibilityIdentifier("takes.undo").disabled(!mayUndo)
            }
            HStack(alignment: .bottom) {
                field("Start frame", value: $first, id: "first")
                field("Finish frame", value: $last, id: "last")
                field("Crossfade (ms)", value: $fade, id: "fade")
                Button("Whole Take", action: selectTake).accessibilityIdentifier("takes.whole").disabled(lane == nil)
            }.textFieldStyle(.roundedBorder)
            HStack(spacing: 18) {
                Toggle("Linked microphones", isOn: Binding(get: { multi && linked }, set: { linked = $0 })).accessibilityIdentifier("takes.link").disabled(!multi)
                Toggle("In mix", isOn: $context).accessibilityIdentifier("takes.context")
                Toggle("Loop", isOn: $loop).accessibilityIdentifier("takes.loop")
            }
            switch candidate {
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            case .success(let plan):
                let joins = plan.joins.map { $0.formatted() }.joined(separator: ", ")
                Text("Proposed fades in frames · " + joins + (plan.joins.contains(0) ? "  ·  0 means no overlap" : ""))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !result.isEmpty { Text(result).font(.callout) }
            Divider()
            HStack {
                Button("Play Take") { audition(proposed: false, plan: edit) }.accessibilityIdentifier("takes.play").disabled(!mayListen || lane == nil)
                Button("Play Comp") { audition(proposed: true, plan: edit) }.accessibilityIdentifier("takes.comp").disabled(!mayListen || edit == nil)
                Button("Play Current") { audition(proposed: true, plan: nil) }.accessibilityIdentifier("takes.current").disabled(!mayListen || lane == nil)
                Button("Stop", action: stop).accessibilityIdentifier("takes.stop").disabled(!session.previewingEdit)
                Spacer()
                Button("Done", action: close).accessibilityIdentifier("takes.done").keyboardShortcut(.cancelAction)
                Button("Use Passage") { apply(edit) }.accessibilityIdentifier("takes.use").keyboardShortcut(.defaultAction)
                    .disabled(edit == nil || !session.editingAvailable || session.captureStarting)
            }
        }
        .padding(20).frame(minWidth: 700, idealWidth: 740)
        .onAppear { focused = true }
        .onChange(of: [first, last, fade]) { stop(); result = "" }
        .onChange(of: [linked, loop, context]) { stop() }
        .onDisappear(perform: stop)
    }

    private func field(_ title: String, value: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout).accessibilityHidden(true)
            TextField(title, text: value).monospacedDigit().shortcutField("takes." + id)
        }
    }

    private func selectTake() {
        guard let lane, let start = lane.regions.map(\.start).min() else { return }
        first = String(start)
        last = String(lane.duration)
    }

    private func neighbour(_ delta: Int) -> TimelineTrack? {
        let takes = lanes
        guard let index = takes.firstIndex(where: { $0.id == selected }), takes.indices.contains(index + delta) else { return nil }
        return takes[index + delta]
    }

    private func compare(_ delta: Int) {
        guard let target = neighbour(delta) else { return }
        held = false
        selected = target.id
        audition(proposed: false, plan: nil, comparing: true, take: target)
    }

    private func undo() {
        guard mayUndo else { return }
        stop()
        session.undoManager?.undo()
        result = "Passage restored."
        lastComp = nil
        focused = true
        session.speech.speak(result)
    }

    private func stop() {
        held = false
        if session.previewingEdit { session.halt() }
    }

    private func audition(proposed: Bool, plan: TimelineProject.Comp?, comparing: Bool = false, take: TimelineTrack? = nil) {
        guard mayListen, let range, let lane = take ?? lane else { return }
        if !comparing { held = false }
        var snapshot = proposed ? plan?.project ?? session.project : session.project
        let pass = lane.takeLane?.pass
        let multi = snapshot.tracks.contains { $0.id != lane.id && $0.takeLane?.pass == pass }
        // Listen to the same set of microphones before and after the edit.
        // Solo already includes routed returns, so leave their mute state alone.
        let targets = plan?.targets ?? Set(snapshot.tracks.compactMap { track -> UUID? in
            guard track.id == lane.id || (linked && multi && track.takeLane?.pass == pass) else { return nil }
            return track.takeLane?.destination
        })
        for index in snapshot.tracks.indices {
            let track = snapshot.tracks[index]
            let auditioned = proposed ? targets.contains(track.id) :
                (track.id == lane.id || (linked && multi && track.takeLane?.pass == pass))
            if auditioned {
                snapshot.tracks[index].muted = false
                snapshot.tracks[index].solo = !context
            } else {
                snapshot.tracks[index].solo = false
                if targets.contains(track.id) || track.takeLane != nil { snapshot.tracks[index].muted = true }
            }
        }
        let settings = AuditionContext(.takes, session.defaults)
        let contextSpan = settings.span(around: range, in: 0..<session.duration, rate: session.rate)
        // Use exactly the same project frames on each comparison. A shorter
        // source has silence at its missing end, never a shifted selection.
        let span = proposed || comparing ? contextSpan.range : range
        let version = proposed ? (plan == nil ? "Current comp" : "Proposed comp") : session.trackNames[lane]
        var message = "\(version) · Frames \(span.lowerBound)–\(span.upperBound)"
        if !proposed && ((lane.regions.map(\.start).min() ?? span.upperBound) > span.lowerBound || lane.duration < span.upperBound) {
            message += " · Silence outside this take"
        }
        result = message
        session.speech.speak(message)
        let sequence = try? settings.sequence(for: span, rate: session.rate, looping: loop)
        session.play(1, from: span.lowerBound, until: span.upperBound, purpose: .browserAudition(snapshot), sequence: sequence)
    }

    private func apply(_ plan: TimelineProject.Comp?) {
        guard let range, let plan, session.editingAvailable, !session.captureStarting else { return }
        stop()
        if session.commit(plan.project, action: "Use Take Passage") {
            session.selection = range
            session.position = range.lowerBound
            lastComp = session.revision
            result = "Used \(lane.map { session.trackNames[$0] } ?? "take") on \(plan.targets.count) track\(plan.targets.count == 1 ? "" : "s")."
            session.speech.speak(result)
            focused = true
        }
    }
}

/// All lanes share the project time axis. The tinted interval is the proposed
/// passage. The labels expose the same boundaries without relying on colour.
private struct TakeStrip: View {
    let track: TimelineTrack
    let name: String
    let duration: Int
    let range: Range<Int>?
    let comp: Bool
    let decisions: TakeDecisions?

    var body: some View {
        let title = (comp ? "Comp · " : "") + name
        let bounds = "\(track.regions.map(\.start).min() ?? 0) – \(track.duration)"
        let chosen = decisions?.chosen(track.id) ?? []
        let usage = comp ? "Current" : chosen.isEmpty ? "Unused" : "In comp"
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Text(usage + " · " + bounds).monospacedDigit().font(.caption).foregroundStyle(.secondary)
            }.frame(width: 206, alignment: .leading)
            Canvas { graphics, size in
                let scale = size.width / Double(max(1, duration))
                for region in track.regions {
                    let rect = CGRect(x: Double(region.start) * scale, y: 4, width: max(1, Double(region.source.count) * scale), height: size.height - 8)
                    let path = Path(roundedRect: rect, cornerRadius: 3)
                    graphics.fill(path, with: .color(comp ? .teal : .indigo))
                    graphics.stroke(path, with: .color(.primary.opacity(0.6)), lineWidth: 1)
                }
                if comp {
                    for part in decisions?.passages ?? [] {
                        if let join = part.join {
                            graphics.fill(Path(CGRect(x: Double(join) * scale, y: 1, width: 2, height: size.height - 2)),
                                          with: .color(.primary))
                        }
                        if let fade = part.fade {
                            let rect = CGRect(x: Double(fade.lowerBound) * scale, y: 4,
                                              width: max(2, Double(fade.count) * scale), height: size.height - 8)
                            graphics.fill(Path(rect), with: .color(.yellow.opacity(0.75)))
                        }
                    }
                } else {
                    // A separate stripe marks every retained passage even
                    // when the new proposal overlaps a previous choice.
                    for interval in chosen {
                        let rect = CGRect(x: Double(interval.lowerBound) * scale, y: 1, width: max(1, Double(interval.count) * scale), height: 8)
                        graphics.fill(Path(rect), with: .color(.teal))
                        graphics.stroke(Path(rect), with: .color(.primary), lineWidth: 1)
                    }
                }
                if let range {
                    let rect = CGRect(x: Double(range.lowerBound) * scale, y: 1, width: Double(range.count) * scale, height: size.height - 2)
                    graphics.fill(Path(rect), with: .color(.orange.opacity(0.34)))
                    graphics.stroke(Path(rect.insetBy(dx: 1, dy: 0)), with: .color(.primary), lineWidth: 2)
                }
            }.frame(height: 34).background(.quaternary, in: .rect(cornerRadius: 4))
        }.padding(.vertical, 4)
            .accessibilityElement(children: .ignore).accessibilityLabel(title)
            .accessibilityValue("\(usage), frames \(bounds), \(track.regions.count) clips. " + chosen.map {
                "Used from \($0.lowerBound) to \($0.upperBound)"
            }.joined(separator: ". "))
    }
}
