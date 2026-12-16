import SwiftUI

extension View {
    /// Attach to the header or another part of the disclosure that stays
    /// mounted. Supply only children applicable to the current operation.
    /// A shortcut to a collapsed field should open it and do the same thing
    /// as the shortcut would do after a manual disclosure.
    func revealShortcuts(_ targets: [ShortcutTarget], whenExpanded expanded: Binding<Bool>) -> some View {
        background {
            ShortcutDisclosure(targets: targets, expanded: expanded)
                .frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }
}

struct ShortcutDisclosure: NSViewRepresentable {
    let targets: [ShortcutTarget]
    @Binding var expanded: Bool
    @Environment(\.isEnabled) private var enabled
    @MainActor private static let markers = NSHashTable<Marker>.weakObjects()

    init(targets: [ShortcutTarget], expanded: Binding<Bool>) {
        self.targets = targets
        _expanded = expanded
    }

    final class Marker: NSView {
        var disclosure: ShortcutDisclosure?
        var dispatch: Task<Void, Never>?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func reveal(_ target: ShortcutTarget, in window: NSWindow) -> Bool {
            guard self.window === window, !isHiddenOrHasHiddenAncestor, let disclosure,
                  disclosure.enabled, disclosure.targets.contains(target) else { return false }
            let visible = window.isVisible
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { disclosure.expanded = true }
            dispatch?.cancel()
            dispatch = nil
            // A hosting view usually materialises its new controls during
            // layout. A nested SwiftUI form can defer that until its next
            // transaction. Retry only when the control does not exist yet.
            window.contentView?.layoutSubtreeIfNeeded()
            if let actual = currentAction(target, in: window) {
                if actual.enabled { _ = actual.perform() }
                return true
            }
            dispatch = Task { @MainActor [weak self, weak window] in
                for _ in 0..<3 {
                    await Task.yield()
                    guard !Task.isCancelled, let self, let window, self.window === window,
                          !self.isHiddenOrHasHiddenAncestor, !visible || window.isKeyWindow,
                          window.attachedSheet == nil, let section = self.disclosure,
                          section.enabled, section.targets.contains(target) else { return }
                    window.contentView?.layoutSubtreeIfNeeded()
                    if let actual = self.currentAction(target, in: window) {
                        if actual.enabled { _ = actual.perform() }
                        return
                    }
                }
            }
            return true
        }

        private func currentAction(_ target: ShortcutTarget, in window: NSWindow) -> InterfaceShortcuts.Action? {
            guard disclosure?.expanded == true else { return nil }
            return InterfaceShortcuts.match([target], in: InterfaceShortcuts.shared.visibleControls(in: window))
        }
    }

    /// Synthetic events can wait for deferred dispatch without assuming
    /// that an arbitrary number of layout passes has elapsed.
    static func pending(in window: NSWindow) -> Task<Void, Never>? {
        let tasks = markers.allObjects.filter { $0.window === window }.compactMap(\.dispatch)
        guard !tasks.isEmpty else { return nil }
        return Task { for task in tasks { await task.value } }
    }


    func makeNSView(context: Context) -> Marker {
        let view = Marker()
        view.setAccessibilityElement(false)
        Self.markers.add(view)
        return view
    }

    func updateNSView(_ view: Marker, context: Context) { view.disclosure = self }

    static func actions(in window: NSWindow, scope: String) -> [InterfaceShortcuts.Action] {
        markers.allObjects.flatMap { marker -> [InterfaceShortcuts.Action] in
            guard marker.window === window, !marker.isHiddenOrHasHiddenAncestor,
                  let section = marker.disclosure, !section.expanded else { return [] }
            return section.targets.filter { $0.applies(toScope: scope) }.map { target in
                // Preserve actions assigned before settings controls had
                // stable identifiers, even while the real row is folded.
                let old = SettingsControlShortcuts.previous(scope: scope, name: target.controlName ?? "",
                                                             verb: target.controlAction ?? "")
                return .init(target: target, previousTarget: old, enabled: section.enabled) { [weak marker, weak window] in
                    guard let marker, let window else { return false }
                    return marker.reveal(target, in: window)
                }
            }
        }
    }
}
