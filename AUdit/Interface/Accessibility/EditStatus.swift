import AppKit
import SwiftUI

struct EditStatusSnapshot {
    let transport: String
    let playhead: Int
    let range: Range<Int>
    let rate: Double
    let target: String
    let lastEdit: String?
    let warnings: [String]
    var lastInputFault: String?

    var recordingMessages: [String] {
        if let lastInputFault, !warnings.contains(lastInputFault) { return warnings + [lastInputFault] }
        return warnings
    }
}

@MainActor
final class EditStatusWindow: NSWindowController, NSWindowDelegate {
    static let enabledKey = "showEditStatus"
    static let refreshKey = "liveEditStatus"
    static let unitsKey = "editStatusUnits"
    // Keep one panel per editor identity. It remembers the responder to restore on close and
    // observes its owner's lifetime.
    private static var panels: [ObjectIdentifier: EditStatusWindow] = [:]
    private weak var originWindow: NSWindow?
    private weak var previousFocus: NSResponder?
    private let ownerID: ObjectIdentifier

    static func canShow(in window: NSWindow?) -> Bool {
        guard let window, window.attachedSheet == nil,
              let document = window.windowController?.document as? NSDocument,
              (document.activeTimeline?.defaults ?? .standard).bool(forKey: enabledKey) else { return false }
        return (document as? SoundDocument)?.session != nil || document.activeTimeline != nil
    }

    @discardableResult static func show(in window: NSWindow?) -> Bool {
        guard canShow(in: window), let window, let document = window.windowController?.document as? NSDocument else { return false }
        let id = ObjectIdentifier(window)
        if let panel = panels[id] { panel.showWindow(nil); panel.window?.makeKey(); return true }
        let controller = EditStatusWindow(owner: window, document: document)
        panels[id] = controller
        controller.showWindow(nil)
        controller.window?.makeKey()
        return true
    }

    private init(owner: NSWindow, document: NSDocument) {
        originWindow = owner
        previousFocus = owner.firstResponder
        ownerID = ObjectIdentifier(owner)
        let content = EditStatusView(snapshot: { [weak document] in
            let lastEdit = document?.documentUndoHistory?.lastEditDescription
            if let timeline = document?.activeTimeline {
                let tracks = timeline.project.tracks.filter { timeline.selectedTracks.contains($0.id) }
                let target = tracks.isEmpty ? "No tracks selected" : tracks.map(\.name).joined(separator: ", ") + " · " + timeline.passageChannel.title
                let clipped = timeline.playbackPeakHold.master.keys.sorted().filter { timeline.playbackPeakHold.master[$0]?.clipped == true }
                let warnings = clipped.map { "Master channel \($0 + 1) reached full scale." } + timeline.liveWarnings
                return EditStatusSnapshot(transport: timeline.status, playhead: timeline.currentPosition(), range: timeline.selection,
                                          rate: timeline.rate, target: target, lastEdit: lastEdit,
                                          warnings: warnings + [timeline.monitorStatus, timeline.errorMessage].compactMap { $0 },
                                          lastInputFault: timeline.speech.lastRecordingFault)
            }
            if let sound = (document as? SoundDocument)?.session {
                let clipped = sound.meter.held.keys.sorted().filter { sound.meter.held[$0]?.clipped == true }
                let position = sound.dictation.active ? sound.dictation.frame : sound.position
                let state = sound.dictation.phase == .starting ? "Preparing recording" : sound.transportLabel
                return EditStatusSnapshot(transport: state, playhead: position, range: sound.selection,
                                          rate: sound.clip.sampleRate, target: sound.channelSummary, lastEdit: lastEdit,
                                          warnings: clipped.map { "Channel \($0 + 1) reached full scale." } +
                                              sound.dictation.liveWarnings + [sound.playbackError].compactMap { $0 },
                                          lastInputFault: sound.speech.lastRecordingFault)
            }
            return nil
        }, close: { [weak owner] in if let owner { Self.panels[ObjectIdentifier(owner)]?.close() } })
        let panel = NSPanel(contentViewController: ShortcutSurface.hosting(content.defaultAppStorage(document.activeTimeline?.defaults ?? .standard)))
        panel.title = "Edit Status"
        panel.styleMask = [.titled, .closable, .resizable, .utilityWindow]
        panel.isReleasedWhenClosed = false
        RelatedDocumentWindows.shared.attach(panel, to: document, title: "Edit Status")
        panel.hidesOnDeactivate = false
        panel.center()
        super.init(window: panel)
        panel.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(ownerClosing(_:)), name: NSWindow.willCloseNotification, object: owner)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func ownerClosing(_ notification: Notification) {
        originWindow = nil
        close()
    }

    // Return keyboard focus to the previous responder when the originating window is still
    // usable.
    func windowWillClose(_ notification: Notification) {
        Self.panels.removeValue(forKey: ownerID)
        guard NSApp.keyWindow == nil || window?.isKeyWindow == true, let owner = originWindow, owner.isVisible else { return }
        owner.makeKey()
        if let previousFocus { owner.makeFirstResponder(previousFocus) }
    }
}

struct EditStatusView: View {
    let snapshot: () -> EditStatusSnapshot?
    let close: () -> Void
    @AppStorage(EditStatusWindow.enabledKey) private var enabled = false
    @AppStorage(EditStatusWindow.refreshKey) private var live = false
    @AppStorage(EditStatusWindow.unitsKey) private var units = "time"
    @State private var captured: EditStatusSnapshot?
    @FocusState private var summaryFocused: Bool
    @AccessibilityFocusState(for: .voiceOver) private var readingSummary: Bool

    var body: some View {
        let info = live ? snapshot() : captured
        VStack(alignment: .leading, spacing: 12) {
            if let info {
                ScrollView {
                    Text(summary(info)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        .focusable().focused($summaryFocused).accessibilityIdentifier("editStatus.summary")
                        .accessibilityFocused($readingSummary)
                        .helpTag("Read or select this summary of the current edit.")
                }
            }
            HStack {
                Button("Refresh") { captured = snapshot(); summaryFocused = true; readingSummary = true }
                    .accessibilityIdentifier("editStatus.refresh").disabled(live)
                    .helpTag("Replace the displayed snapshot with the current edit state.")
                Button("Copy Status") {
                    guard let info else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(summary(info), forType: .string)
                }.accessibilityIdentifier("editStatus.copy").disabled(info == nil)
                    .helpTag("Copy the displayed status text to the macOS clipboard.")
                Spacer()
                Button("Close", action: close).keyboardShortcut(.cancelAction)
                    .helpTag("Close the readout and return to the editor.")
            }
        }.padding(16).frame(minWidth: 360, minHeight: 240)
            .shortcutScope("Edit Status")
            .onAppear { captured = snapshot(); summaryFocused = true; readingSummary = true }
            .onChange(of: live) { _, _ in captured = snapshot() }
            .onChange(of: enabled) { _, new in if !new { close() } }
    }

    // Use the chosen units to describe either the initial snapshot or the live editor.
    private func summary(_ info: EditStatusSnapshot) -> String {
        func time(_ frame: Int) -> String {
            units == "frames" ? "\(frame.formatted()) frames" : EditorTime.string(frame: frame, rate: info.rate)
        }
        return (["Transport: \(info.transport)", "Playhead: \(time(info.playhead))", "Selection start: \(time(info.range.lowerBound))",
                 "Selection finish: \(time(info.range.upperBound))", "Selection length: \(time(info.range.count))", "Edit target: \(info.target)",
                 "Last edit: \(info.lastEdit ?? "None")"] + info.recordingMessages.map { "Warning: \($0)" }).joined(separator: "\n")
    }
}
