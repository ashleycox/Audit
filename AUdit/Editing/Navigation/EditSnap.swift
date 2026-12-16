import Foundation

/// Pointer tolerances are measured on screen. The zero crossing, if present,
/// already passed its own time-based search and needs no second threshold.
struct EditSnap {
    struct Match: Equatable {
        let frame: Int
        let label: String
        let priority: Int
    }

    enum Priority: String, CaseIterable {
        case automatic = "Standard"
        case nearest = "Nearest"
        case marker = "Markers first"
        case edge = "Clip edges first"
        case grid = "Time grid first"
        case zero = "Zero crossings first"
    }

    let markers, edges, anchors, grid: CGFloat?
    let gridSeconds: Double
    let rule: Priority
    private let timeline: Bool

    init(defaults: UserDefaults, timeline: Bool = false) {
        self.timeline = timeline
        func radius(_ key: String, enabled: Bool, tolerance: Double = 7) -> CGFloat? {
            guard defaults.object(forKey: key) as? Bool ?? enabled else { return nil }
            let stored = defaults.object(forKey: key + ".radius") as? Double ?? tolerance
            return stored.isFinite ? min(40, max(1, stored)) : tolerance
        }
        markers = timeline ? radius("snap.timelineMarkers", enabled: true)
                           : radius("snapSelectionToMarkers", enabled: false, tolerance: 8)
        edges = radius("snap.clipEdges", enabled: true)
        anchors = timeline ? radius("snap.headAndBrackets", enabled: true) : nil
        grid = radius("snap.timeGrid", enabled: false)
        let ms = defaults.object(forKey: "snap.gridMS") as? Double ?? 100
        gridSeconds = ms.isFinite ? min(60_000, max(0.01, ms)) / 1_000 : 0.1
        rule = Priority(rawValue: defaults.string(forKey: "snap.priority") ?? "") ?? .automatic
    }

    func resolve(frame: Int, scale: WaveformTimeScale, rate: Double, markers: [Int], edges: [Int],
                 anchors: [Int] = [], zero: Int?, bypass: Bool, bounds: ClosedRange<Int> = 0...Int.max) -> Match? {
        guard !bypass, frame >= 0, scale.width > 0, !scale.range.isEmpty else { return nil }
        var result: Match?
        func offer(_ value: Int, _ kind: Priority, _ label: String, tolerance: CGFloat?) {
            guard value >= 0, bounds.contains(value) else { return }
            if let tolerance {
                let points = CGFloat(abs(value - frame)) * scale.width / CGFloat(scale.range.count)
                guard points <= tolerance else { return }
            }
            let priority: Int
            switch rule {
            case .automatic: priority = timeline || kind == .marker ? 0 : 1
            case .nearest: priority = 0
            default: priority = rule == kind ? 0 : 1
            }
            // For equal distances, keep the earlier frame, and a named marker
            // in preference to another target at exactly that same frame.
            if let result, (priority, abs(value - frame), value) >=
                (result.priority, abs(result.frame - frame), result.frame) { return }
            result = Match(frame: value, label: label, priority: priority)
        }
        if let tolerance = self.markers {
            for marker in markers { offer(marker, .marker, "Marker", tolerance: tolerance) }
        }
        if let tolerance = self.edges {
            for edge in edges { offer(edge, .edge, "Clip edge", tolerance: tolerance) }
        }
        if let tolerance = self.anchors {
            for anchor in anchors { offer(anchor, .automatic, "Playhead or bracket", tolerance: tolerance) }
        }
        if let grid, rate.isFinite, rate > 0 {
            // Round each grid line independently so non-integer frame
            // intervals do not accumulate drift over a long programme.
            let interval = max(1, rate * gridSeconds)
            let line = ((Double(frame) / interval).rounded() * interval).rounded()
            if line < Double(Int.max) { offer(Int(line), .grid, "Time grid", tolerance: grid) }
        }
        if let zero { offer(zero, .zero, "Zero crossing", tolerance: nil) }
        return result
    }
}

struct PointerPolicy {
    enum Drag: String, CaseIterable {
        case select = "Start a new selection"
        case move = "Move the selection"
        case extend = "Adjust the nearer bracket"
    }
    enum Anchor: String, CaseIterable {
        case pointer = "Pointer"
        case playhead = "Playhead"
        case selection = "Selection centre"
    }

    let dragThreshold, edgeSpeed: CGFloat
    let reverseScroll: Bool
    let selectedDrag: Drag
    let anchor: Anchor

    init(defaults: UserDefaults, timeline: Bool = false) {
        let threshold = defaults.double(forKey: "pointer.dragThreshold")
        dragThreshold = threshold.isFinite && threshold > 0 ? min(20, max(1, threshold)) : (timeline ? 2 : 3)
        let speed = defaults.object(forKey: "pointer.edgeSpeed") as? Double ?? 1
        edgeSpeed = speed.isFinite ? min(4, max(0, speed)) : 1
        reverseScroll = defaults.bool(forKey: "pointer.reverseScroll")
        selectedDrag = Drag(rawValue: defaults.string(forKey: "pointer.selectedDrag") ?? "") ?? .select
        anchor = Anchor(rawValue: defaults.string(forKey: "pointer.zoomAnchor") ?? "") ?? .pointer
    }

    func zoomX(pointer: CGFloat, playhead: Int, selection: Range<Int>, scale: WaveformTimeScale, alternate: Bool) -> CGFloat {
        guard !alternate, anchor != .pointer else { return pointer }
        let focus = anchor == .selection && !selection.isEmpty ? selection.lowerBound + selection.count / 2 : playhead
        // Off-screen anchors should not make a pinch jump to an unrelated part of the file.
        return focus >= scale.range.lowerBound && focus <= scale.range.upperBound ? scale.x(at: focus) : pointer
    }
}
