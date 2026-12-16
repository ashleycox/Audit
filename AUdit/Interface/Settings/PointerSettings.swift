import SwiftUI

/// Each target has its own distance, in screen points at the current zoom.
/// Reuse the original waveform preference so existing choices survive.
enum SnapControl: String, CaseIterable {
    case waveform = "snapSelectionToMarkers"
    case timeline = "snap.timelineMarkers"
    case edges = "snap.clipEdges"
    case anchors = "snap.headAndBrackets"
    case grid = "snap.timeGrid"

    var key: String { rawValue }
    var enabled: Bool { self != .waveform && self != .grid }
    var radius: Double { self == .waveform ? 8 : 7 }
    var title: String {
        switch self {
        case .waveform: "Snap selection to nearby markers"
        case .timeline: "Snap clips to markers"
        case .edges: "Snap clips to other clip edges"
        case .anchors: "Snap clips to the playhead and brackets"
        case .grid: "Snap to the time grid"
        }
    }
    var radiusLabel: String { title + ", tolerance (points)" }
}

struct PointerSettings: View {
    @AppStorage("pointer.dragThreshold") private var threshold = 0.0
    @AppStorage("pointer.edgeSpeed") private var speed = 1.0
    @AppStorage("pointer.reverseScroll") private var reverse = false
    @AppStorage("pointer.selectedDrag") private var drag = PointerPolicy.Drag.select
    @AppStorage("pointer.zoomAnchor") private var anchor = PointerPolicy.Anchor.pointer
    @AppStorage("snap.gridMS") private var grid = 100.0
    @AppStorage("snap.priority") private var priority = EditSnap.Priority.automatic

    var body: some View {
        SettingsSection(.snap) {
            ForEach(SnapControl.allCases, id: \.self) { SnapRow($0) }
            TextField("Grid interval (ms)", value: $grid, format: .number.grouping(.never))
                .settingIdentifier("snap.gridMS")
                .onSubmit { grid = min(60_000, max(0.01, grid)) }
            Picker("Snap priority", selection: $priority) {
                ForEach(EditSnap.Priority.allCases, id: \.self) { Text($0.rawValue) }
            }.settingIdentifier("snap.priority")
            Text("Standard prefers waveform markers and the nearest timeline target. Tolerances are in screen points. Hold Option to ignore snapping.")
                .font(.callout).foregroundStyle(.secondary)
        }
        SettingsSection(.pointer) {
            Picker("Pinch to zoom about", selection: $anchor) {
                ForEach(PointerPolicy.Anchor.allCases, id: \.self) { Text($0.rawValue) }
            }.settingIdentifier("pointer.zoomAnchor")
            Picker("Drag inside a selection", selection: $drag) {
                ForEach(PointerPolicy.Drag.allCases, id: \.self) { Text($0.rawValue) }
            }.settingIdentifier("pointer.selectedDrag")
            SharedSetting("Drag threshold", pane: .editing, key: "pointer.dragThreshold") {
                Picker("Drag threshold", selection: $threshold) {
                    Text("Standard").tag(0.0)
                    ForEach(1...20, id: \.self) { value in
                        Text(value == 1 ? "1 point" : "\(value) points").tag(Double(value))
                    }
                }.accessibilityIdentifier("pointer.dragThreshold")
            }
            SharedSetting("Edge scrolling speed", pane: .editing, key: "pointer.edgeSpeed") {
                Picker("Edge scrolling speed", selection: $speed) {
                    Text("Off").tag(0.0)
                    ForEach([0.25, 0.5, 1, 2, 4], id: \.self) { Text($0.formatted(.percent)) }
                }.accessibilityIdentifier("pointer.edgeSpeed")
            }
            SharedSetting("Reverse horizontal scrolling", pane: .editing, key: "pointer.reverseScroll") {
                Toggle("Reverse horizontal scrolling", isOn: $reverse).accessibilityIdentifier("pointer.reverseScroll")
            }
            Text("Option-drag to start a new selection. Option-pinch to zoom about the pointer.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct SnapRow: View {
    let target: SnapControl
    @AppStorage private var enabled: Bool
    @AppStorage private var radius: Double

    init(_ target: SnapControl) {
        self.target = target
        _enabled = AppStorage(wrappedValue: target.enabled, target.key)
        _radius = AppStorage(wrappedValue: target.radius, target.key + ".radius")
    }

    var body: some View {
        HStack {
            Toggle(target.title, isOn: $enabled)
                .settingIdentifier(target.key)
                .toggleStyle(.checkbox)
            Spacer()
            HStack(spacing: 4) {
                TextField(target.radiusLabel, value: $radius, format: .number)
                    .labelsHidden().frame(width: 48).multilineTextAlignment(.trailing)
                    .accessibilityLabel(target.radiusLabel)
                    .accessibilityIdentifier(target.key + ".radius")
                    .onSubmit { radius = min(40, max(1, radius)) }
                Text("pt").foregroundStyle(.secondary)
            }.projectSetting(target.key + ".radius")
        }
    }
}
