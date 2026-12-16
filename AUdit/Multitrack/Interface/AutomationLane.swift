import SwiftUI

struct AutomationLane: View {
    let session: TimelineSession
    let track: TimelineTrack
    @State private var gesture: Gesture?
    @State private var showNumbers = false

    private struct Gesture {
        let revision: UUID
        let origin: CGPoint
        let time: Int
        let point: MixEnvelope.Point?
        var frames: Set<Int>
        var draft: MixEnvelope?
        var preview: Set<Int>?
    }

    static var targets: Set<ShortcutTarget> {
        TrackShortcutCatalogue.controls("Multitrack", [
            "envelope.toggle": "Show Automation Lane", "envelope.parameter": "Automation Parameter",
            "envelope.previous": "Previous Automation Point", "envelope.next": "Next Automation Point",
            "envelope.earlier": "Move Points Earlier", "envelope.later": "Move Points Later",
            "envelope.lower": "Lower Points", "envelope.raise": "Raise Points", "envelope.delete": "Remove Points",
            "envelope.all": "Select All Points", "envelope.numeric": "Mix Automation", "envelope.close": "Collapse Lane"
        ])
    }

    private func identifier(_ key: String) -> String {
        (session.preferredTimelineLane == track.id ? "envelope." : "envelope.\(track.id).") + key
    }

    private var state: AutomationSelection { session.automationSelection(for: track) }
    private var parameter: TrackAutomation.Parameter { state.parameter }
    private var lane: MixEnvelope { track.automation?[parameter] ?? MixEnvelope() }
    private var editable: Bool { session.canWriteAutomation(track) }
    private var fallback: Double {
        switch parameter {
        case .pan: track.pan
        case .wet: 100
        case .send, .gain: 0
        }
    }
    private var step: Double { parameter == .pan ? 0.01 : parameter == .wet ? 1 : 0.1 }
    private var readout: String {
        let frame = session.position
        let amount = lane.value(frame, fallback: fallback)
        let text = amount.formatted(.number.precision(.fractionLength(0...2)))
        let current = (gesture?.draft ?? lane).points.last { $0.frame <= frame }
        let ramp = lane.bypass ? "Bypassed" : (current?.ramp ?? lane.points.first?.ramp ?? track.initialRamp).rawValue
        let count = gesture?.preview?.count ?? state.frames.count
        return "\(parameter.rawValue) \(text) · \(ramp) · \(count) selected"
    }

    var body: some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    Picker("Automation Parameter", selection: Binding(get: { parameter }, set: {
                        select(AutomationSelection(parameter: $0))
                    })) {
                        ForEach(TrackAutomation.Parameter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 120).accessibilityIdentifier(identifier("parameter"))
                    button("Mix Automation", "list.number", "numeric", available: editable) {
                        session.halt()
                        showNumbers = true
                    }
                    button("Previous Point", "chevron.left", "previous", available: neighbour(-1) != nil) { navigate(-1) }
                    button("Next Point", "chevron.right", "next", available: neighbour(1) != nil) { navigate(1) }
                    button("Select All Points", "checkmark.circle", "all", available: !lane.points.isEmpty) {
                        select(AutomationSelection(parameter: parameter, frames: Set(lane.points.map(\.frame))))
                    }
                    nudge("Move Earlier by One Frame", "arrow.left", "earlier", -1, 0)
                    nudge("Move Later by One Frame", "arrow.right", "later", 1, 0)
                    nudge("Lower Points", "arrow.down", "lower", 0, -step)
                    nudge("Raise Points", "arrow.up", "raise", 0, step)
                    button("Remove Points", "trash", "delete", available: editable && !state.frames.isEmpty) {
                        var updated = lane
                        let selected = state.frames
                        updated.points.removeAll { selected.contains($0.frame) }
                        session.writeLane(updated, on: track, selection: AutomationSelection(parameter: parameter))
                    }
                    button("Collapse Lane", "chevron.up", "close", available: session.timelineNavigationAvailable) {
                        session.toggleAutomationLane(track.id)
                    }
                }.labelStyle(.iconOnly).controlSize(.small)
            }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
            Text(readout).font(.caption.monospacedDigit()).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            GeometryReader { geometry in
                graph
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in update(value.location, in: geometry.size) }
                        .onEnded { _ in finish() })
                    .accessibilityElement()
                    .accessibilityLabel(session.trackNames[track] + " automation")
                    .accessibilityValue(readout)
                    .helpTag("Click to place a point. Shift-click to select several points. Drag a point to move the selection.")
            }
            .frame(height: 94)
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showNumbers) {
            MixAutomationView(session: session, track: track) { showNumbers = false }
        }
        .onChange(of: session.revision) { gesture = nil }
        .onChange(of: parameter) { gesture = nil }
        .onExitCommand { gesture = nil }
    }

    private var graph: some View {
        let range = session.visibleRange
        let points = gesture?.draft ?? lane
        let frames = gesture?.preview ?? state.frames
        let limits = parameter.bounds
        let base = fallback
        let head = session.position
        return Canvas { context, size in
            guard size.width > 0, !range.isEmpty else { return }
            let width = Double(size.width)
            let plot = max(1, size.height - 12)
            func x(_ frame: Int) -> CGFloat { CGFloat(frame - range.lowerBound) / CGFloat(range.count) * width }
            func y(_ value: Double) -> CGFloat { 6 + plot * (limits.upperBound - value) / (limits.upperBound - limits.lowerBound) }
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(bounds), with: .color(.primary.opacity(0.035)))
            context.fill(Path(CGRect(x: 0, y: y(base), width: size.width, height: 1)), with: .color(.secondary.opacity(0.6)))
            // Use playback's interpolation at each pixel, including the curve
            // entering from a point before the visible start.
            var curve = Path()
            for column in 0...Int(ceil(width)) {
                let time = range.lowerBound + Int(min(1, Double(column) / width) * Double(range.count))
                let point = CGPoint(x: CGFloat(column), y: y(points.value(time, fallback: base)))
                if column == 0 { curve.move(to: point) }
                else { curve.addLine(to: point) }
            }
            context.stroke(curve, with: .color(points.bypass ? .secondary : .accentColor), lineWidth: 2)
            for point in points.points where (range.lowerBound...range.upperBound).contains(point.frame) {
                let selected = frames.contains(point.frame)
                let centre = CGPoint(x: x(point.frame), y: y(point.value))
                let r: CGFloat = selected ? 5 : 3.5
                let dot = Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2*r, height: 2*r))
                context.fill(dot, with: .color(selected ? .orange : .accentColor))
                context.stroke(dot, with: .color(.primary), lineWidth: selected ? 1.6 : 0.7)
            }
            context.fill(Path(CGRect(x: x(head), y: 0, width: 1, height: size.height)), with: .color(.red))
        }
    }

    private func update(_ point: CGPoint, in size: CGSize) {
        guard session.timelineNavigationAvailable, !session.visibleRange.isEmpty, size.width > 0 else { return }
        let range = session.visibleRange
        let time = range.lowerBound + Int((min(1, max(0, point.x / size.width)) * CGFloat(range.count)).rounded())
        let bounds = parameter.bounds
        let height = max(1, size.height - 12)
        let scale = (bounds.upperBound - bounds.lowerBound) / height
        let value = min(bounds.upperBound, max(bounds.lowerBound, bounds.upperBound - (point.y - 6) * scale))
        if gesture == nil {
            let hit = lane.points.compactMap { p -> (MixEnvelope.Point, Double)? in
                let dx = Double(p.frame - time) * size.width / Double(range.count)
                let dy = (p.value - value) / scale
                let distance = hypot(dx, dy)
                return distance <= 8 ? (p, distance) : nil
            }.min { $0.1 < $1.1 }?.0
            var selected = state.frames
            if let hit {
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    if !selected.insert(hit.frame).inserted { selected.remove(hit.frame) }
                } else if !selected.contains(hit.frame) { selected = [hit.frame] }
                select(AutomationSelection(parameter: parameter, frames: selected))
            }
            gesture = Gesture(revision: session.revision, origin: point, time: time, point: hit, frames: selected)
        }
        guard editable, let original = gesture else { return }
        if let hit = original.point {
            guard original.frames.contains(hit.frame) else { return }
            let delta = time - original.time
            let amount = (original.origin.y - point.y) * scale
            let draft = lane.moving(original.frames, by: delta, amount: amount, within: bounds, duration: session.duration)
            gesture?.draft = draft
            gesture?.preview = draft == nil ? nil : Set(original.frames.map { $0 + delta })
        } else {
            var draft = lane
            draft.set(.init(frame: time, value: value, ramp: track.initialRamp))
            gesture?.draft = draft
            gesture?.preview = [time]
        }
    }

    private func finish() {
        defer { gesture = nil }
        guard let gesture, gesture.revision == session.revision, let draft = gesture.draft, let frames = gesture.preview else { return }
        session.writeLane(draft, on: track, selection: AutomationSelection(parameter: parameter, frames: frames))
    }

    private func select(_ selection: AutomationSelection) {
        session.panels.pointSelection[track.id] = selection
        session.setTrackCommandTarget(track.id)
    }

    private func neighbour(_ delta: Int) -> MixEnvelope.Point? {
        if delta < 0 {
            let time = state.frames.min() ?? session.position
            return lane.points.last { $0.frame < time }
        }
        let time = state.frames.max() ?? session.position
        return lane.points.first { $0.frame > time }
    }

    private func navigate(_ direction: Int) {
        if let point = neighbour(direction) {
            var frames = NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? state.frames : []
            frames.insert(point.frame)
            select(AutomationSelection(parameter: parameter, frames: frames))
            if !session.visibleRange.contains(point.frame) { session.centreOverview(on: point.frame) }
            session.speech.speak("\(parameter.rawValue) \(point.value.formatted()), frame \(point.frame), \(point.ramp.rawValue)")
        }
    }

    private func nudge(_ title: String, _ icon: String, _ key: String, _ delta: Int, _ amount: Double) -> some View {
        let selected = state.frames
        let draft = lane.moving(selected, by: delta, amount: amount, within: parameter.bounds, duration: session.duration)
        return button(title, icon, key, available: editable && draft != nil) {
            if let draft {
                session.writeLane(draft, on: track, selection: AutomationSelection(parameter: parameter, frames: Set(selected.map { $0 + delta })))
            }
        }
    }

    private func button(_ label: String, _ icon: String, _ key: String, available: Bool, action: @escaping () -> Void) -> some View {
        Button(label, systemImage: icon, action: action).accessibilityIdentifier(identifier(key))
            .disabled(!available || !session.timelineNavigationAvailable)
            .hoverHelpTag(label)
    }
}
