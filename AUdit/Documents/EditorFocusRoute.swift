import AppKit
import SwiftUI

extension EditorCommand {
    var routesEditorFocus: Bool {
        self == .nextEditorArea || self == .previousEditorArea || self == .returnToEditorControl
    }
}

/// One route per document window. A shortcut never consults the last
/// active editor or a panel owned by another document. Keep only weak
/// references to responders so that closing a panel can release its model.
@MainActor final class EditorFocusRoute: NSObject {
    enum Area: CaseIterable {
        case editor, transport, results, inspector
    }

    private struct Destination {
        let element: AnyObject
        let identifier: String
        let area: Area?
        let focused: Bool
    }

    private struct Bookmark {
        weak var view: NSView?
        weak var element: AnyObject?
        let identifier: String?
        let area: Area?
        let selection: NSRange?
    }

    private weak var window: DocumentWindow?
    fileprivate weak var guide: EditorFocusGuide?
    var showsGuide: Bool { guide?.target != nil }

    /// SwiftUI owns the hosting view's subviews. Make the marker part of the
    /// view tree so that replacing an editor also replaces its overlay.
    func controller<Content: View>(for content: Content) -> NSViewController {
        ShortcutSurface.hosting(content.overlay {
            FocusOverlay(route: self)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        })
    }
    private var origin: Bookmark?
    private var sheetOrigin: Bookmark?
    private var recent: [Area: Bookmark] = [:]
    private(set) var currentArea: Area?

    init(window: DocumentWindow) {
        self.window = window
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(clearGuide), name: NSWindow.didResizeNotification, object: window)
        center.addObserver(self, selector: #selector(clearGuide), name: NSWindow.didResignKeyNotification, object: window)
        center.addObserver(self, selector: #selector(beginSheet), name: NSWindow.willBeginSheetNotification, object: window)
        center.addObserver(self, selector: #selector(endSheet), name: NSWindow.didEndSheetNotification, object: window)
    }

    /// The same document window can replace its entire editor on an edit,
    /// undo or redo. A matching identifier in the other editor does not
    /// describe the same control. Discard its history and any queued return.
    private var editorGeneration = 0
    func replaceEditor() {
        editorGeneration &+= 1
        origin = nil
        if sheetOrigin != nil {
            // Keep the return request, discarding the superseded field.
            sheetOrigin = Bookmark(identifier: nil, area: .editor, selection: nil)
        }
        recent.removeAll()
        currentArea = nil
        clearGuide()
    }

    func canPerform(_ command: EditorCommand) -> Bool {
        guard command.routesEditorFocus, let window, window.attachedSheet == nil, window.sheetParent == nil,
              NSApp.modalWindow == nil, (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        return command != .returnToEditorControl || origin != nil
    }

    @discardableResult func perform(_ command: EditorCommand) -> Bool {
        guard canPerform(command), let window else { return false }
        window.contentView?.layoutSubtreeIfNeeded()
        defer { showDestination(in: window) }
        let controls = destinations(in: window)
        if command == .returnToEditorControl {
            guard let origin else { return false }
            self.origin = nil
            if restore(origin, in: window, controls: controls) { return true }
            currentArea = .editor
            return window.focusAudioEditor()
        }
        let saved = bookmark(in: window, controls: controls)
        let from = saved.area ?? currentArea ?? .editor
        recent[from] = saved
        let areas = Area.allCases
        let start = areas.firstIndex(of: from) ?? 0
        let direction = command == .nextEditorArea ? 1 : -1
        for distance in 1...areas.count {
            let area = areas[(start + areas.count + direction * distance) % areas.count]
            if let recent = recent[area], recent.area == area, restore(recent, in: window, controls: controls) {
                if origin == nil { origin = saved }
                return true
            }
            if area == .editor {
                guard window.focusAudioEditor() else { continue }
            } else {
                let choices = controls.filter { $0.area == area && AUditControlEnabled($0.element) }
                // Compact inspectors put the item's details first. Keep
                // the page picker first in a full inspector.
                let first = choices.first { ["play.fill", EditorCommand.playPause.title, "analysis.pane.findings",
                                            "analysis.pane.run", "inspector.details", "inspector.page", "inspector.pin"].contains($0.identifier) }
                guard ([first].compactMap { $0 } + choices).contains(where: {
                    focus($0.element, in: window)
                }) else { continue }
            }
            if origin == nil { origin = saved }
            currentArea = area
            return true
        }
        return false
    }

    /// An empty project has no lane. Put the user on a useful action in
    /// the editor, both at launch and when returning from another area.
    func focusEmptyProject() -> Bool {
        // The first take replaces the import buttons until it either
        // produces a lane or ends without audio. Keep Stop reachable when
        // returning from setup, including with the transport hidden.
        if (window?.windowController?.document as? NSDocument)?.activeTimeline?.firstRecordingTrack != nil {
            return focusControl("recordSetup.stopFirst") || focusControl(EditorCommand.stop.title)
        }
        return focusControl(EmptyEditorActions.identifier(for: .importCreate))
    }

    /// The first native key view of a track list can be its unnamed
    /// scrolling container. Start on the named track header toggle instead.
    func focusTrackControls() -> Bool {
        focusControl(EditorCommand.toggleTimelineTrackHeaders.rawValue)
    }

    private func focusControl(_ name: String) -> Bool {
        guard let window, window.attachedSheet == nil,
              let button = destinations(in: window).first(where: { $0.identifier == name }),
              AUditControlEnabled(button.element), focus(button.element, in: window) else { return false }
        currentArea = .editor
        return true
    }

    /// Focus the keyboard responder that backs a SwiftUI button. Merely
    /// setting its accessibility focus can leave keyboard input on the
    /// hosting view when full keyboard navigation is off.
    private func focus(_ element: AnyObject, in window: DocumentWindow) -> Bool {
        guard let content = window.contentView else { return false }
        if let view = element as? NSView, view.window === window, view.acceptsFirstResponder {
            return window.makeFirstResponder(view)
        }
        let rect = window.convertFromScreen(AUditControlFrame(element))
        window.recalculateKeyViewLoop()
        var seen = Set<ObjectIdentifier>()
        var next = content.nextKeyView
        while let view = next, seen.insert(ObjectIdentifier(view)).inserted {
            next = view.nextKeyView
            guard view.isDescendant(of: content), view.canBecomeKeyView else { continue }
            let frame = view.convert(view.bounds, to: nil)
            guard rect.contains(NSPoint(x: frame.midX, y: frame.midY)),
                  frame.width <= rect.width + 8, frame.height <= rect.height + 8 else { continue }
            if window.makeFirstResponder(view) { return true }
        }
        return InterfaceShortcuts.focus(element, in: window)
    }

    /// SwiftUI can recreate the native wrapper for an unchanged control
    /// while its sheet is open. Resolve a unique identifier in this window
    /// only after trying the original native responder or accessible object.
    private func restore(_ saved: Bookmark, in window: DocumentWindow, controls: [Destination]) -> Bool {
        let identified = controls.filter { !$0.identifier.isEmpty && $0.identifier == saved.identifier && $0.area == saved.area }
        let exact = controls.first { $0.element === saved.element } ?? (identified.count == 1 ? identified[0] : nil)
        if let control = exact, AUditControlEnabled(control.element), focus(control.element, in: window) {
            currentArea = control.area
        } else if let view = saved.view, view.window === window, !view.isHiddenOrHasHiddenAncestor,
                  (view as? NSControl)?.isEnabled != false, view.acceptsFirstResponder, window.makeFirstResponder(view) {
            currentArea = saved.area
        } else { return false }
        if let range = saved.selection, let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
           !editor.hasMarkedText(), NSMaxRange(range) <= editor.string.utf16.count {
            editor.setSelectedRange(range)
        }
        return true
    }

    private func bookmark(in window: DocumentWindow, controls: [Destination]) -> Bookmark {
        let text = window.firstResponder as? NSTextView
        let field = text?.isFieldEditor == true ? text : nil
        let view = field == nil ? window.firstResponder as? NSView : field?.delegate as? NSView
        let focused = controls.first { $0.element === view } ?? controls.first(where: \.focused)
        let editor = view is WaveformInput || view is LaneResponder
        return Bookmark(view: view, element: focused?.element, identifier: focused?.identifier,
                        area: editor ? .editor : focused?.area, selection: field?.selectedRange())
    }

    /// An area transition can move across the full display. Mark its
    /// destination even for controls that the system omits from Tab order.
    /// Once editing resumes, AppKit draws the ordinary control focus ring.
    private func showDestination(in window: DocumentWindow) {
        clearGuide()
        guard let view = window.firstResponder as? NSView, let content = window.contentView,
              view !== content, view.isDescendant(of: content), !(view is NSTextView) else { return }
        guard let guide, guide.window === window else { return }
        let rect = view.convert(view.bounds, to: guide).insetBy(dx: -3, dy: -3).intersection(guide.bounds)
        guard rect.width > 8, rect.height > 8 else { return }
        guide.target = rect
    }

    @objc func clearGuide() {
        guide?.target = nil
    }

    @objc private func beginSheet() {
        clearGuide()
        guard let window else { return }
        sheetOrigin = bookmark(in: window, controls: destinations(in: window))
    }

    @objc private func endSheet() {
        guard let window, let saved = sheetOrigin else { return }
        sheetOrigin = nil
        // End-of-sheet runs before AppKit has always reset attachedSheet.
        // Never move focus if another window took over, or the user already
        // moved to another field while the controller was dismissing.
        let previous = window.firstResponder
        let generation = editorGeneration
        Task { @MainActor [weak self, weak window, weak previous] in
            guard let self, generation == editorGeneration, let window, window.isKeyWindow, window.attachedSheet == nil,
                  window.firstResponder === previous || window.firstResponder === window else { return }
            // Show in Timeline requests a specific row after the last
            // sheet closes. Do not put the invoking button back in focus
            // while the native list is creating that row.
            let timeline = (window.windowController?.document as? NSDocument)?.activeTimeline
            if timeline?.keyboardFocusRequest != nil {
                _ = window.focusAudioEditor()
                return
            }
            // Applying an edit can remove the invoking control. In that
            // case leave the keyboard at the audio, never on a stale field.
            if !self.restore(saved, in: window, controls: self.destinations(in: window)) {
                _ = window.focusAudioEditor()
            }
        }
    }

    /// Discover only on an explicit focus change. Native tab order and
    /// ordinary key events never have to traverse an accessibility tree.
    private func destinations(in window: DocumentWindow) -> [Destination] {
        guard let content = window.contentView else { return [] }
        var output = [Destination]()
        var visited = [ObjectIdentifier: AnyObject]()
        func visit(_ element: AnyObject, group: Area?) {
            guard visited[ObjectIdentifier(element)] == nil else { return }
            visited[ObjectIdentifier(element)] = element
            let id = AUditControlString(element, "AXIdentifier")
            let area: Area?
            if id == "editor.emptyActions" { area = .editor }
            else if id == "editor.transportControls" || id == "editor.selectionControls" || id == "editor.timeReadout" { area = .transport }
            else if id == "analysis.pane" || id.hasPrefix("analysis.pane.") { area = .results }
            else if id.hasPrefix("inspector.") { area = .inspector }
            else { area = group }
            let role = AUditControlString(element, "AXRole")
            let focused = element === window.firstResponder || (AUditAttribute(element, "AXFocused") as? NSNumber)?.boolValue == true
            // NSTextField can report AXUnknown on the view while its
            // separate cell owns the role. Keep its native key responder.
            if focused || (element as? NSControl)?.acceptsFirstResponder == true || ["AXButton", "AXTextField", "AXTextArea", "AXPopUpButton", "AXTable", "AXList",
                           "AXOutline", "AXSlider", "AXCheckBox", "AXMenuButton"].contains(role) {
                output.append(.init(element: element, identifier: id, area: area, focused: focused))
            }
            // Rows are restored by the list's stable selection, never by
            // row offset. Avoid enumerating every finding in a long file.
            if ["AXTable", "AXList", "AXOutline"].contains(role) { return }
            let children = AUditControlChildren(element)
            for child in children { visit(child as AnyObject, group: area) }
            if children.isEmpty, let view = element as? NSView {
                // Plain NSView containers can have native keyboard controls
                // even when they do not vend their own accessibility group.
                for child in view.subviews where !child.isHidden { visit(child, group: area) }
            }
        }
        visit(content, group: nil)
        // Standard text fields can vend an AX cell and put the stable
        // identifier on the owning NSControl instead.
        for view in content.subviews where view is NSControl && !view.isHidden {
            visit(view, group: nil)
        }
        return output
    }
}

/// The route keeps a weak reference. Drawing only the requested rectangle
/// keeps ordinary typing and pointer movement out of the observation loop.
private struct FocusOverlay: NSViewRepresentable {
    let route: EditorFocusRoute

    func makeNSView(context: Context) -> EditorFocusGuide {
        let guide = EditorFocusGuide()
        guide.setAccessibilityElement(false)
        return guide
    }

    func updateNSView(_ guide: EditorFocusGuide, context: Context) {
        route.guide = guide
    }
}

/// A light inner edge and a dark blue outer edge keep the marker visible
/// over either a dark waveform or a light transport bar.
@MainActor fileprivate final class EditorFocusGuide: NSView {
    var target: NSRect? {
        didSet {
            if let oldValue { setNeedsDisplay(oldValue) }
            if let target { setNeedsDisplay(target) }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let target else { return }
        let path = NSBezierPath(roundedRect: target.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6)
        NSColor.white.setStroke()
        path.lineWidth = 4
        path.stroke()
        NSColor(srgbRed: 0.03, green: 0.33, blue: 0.76, alpha: 1).setStroke()
        path.lineWidth = 2
        path.stroke()
    }
}
