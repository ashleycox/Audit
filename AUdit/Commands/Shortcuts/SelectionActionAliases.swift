import AppKit

/// Moved menu items retain the action identifiers saved by layouts that
/// assigned keys directly to the old review buttons. Resolve the session
/// from the owning window, not whichever window happens to be key later.
@MainActor enum SelectionActionAliases {
    typealias Action = InterfaceShortcuts.Action

    /// The former Mix button combined items now located in three menus.
    /// Copy the current native items so key equivalents, targets and menu
    /// validation continue to follow the originating window.
    static func mixMenu(in menuBar: NSMenu) -> NSMenu? {
        let mix = NSMenu(title: "Mix")
        func copyCommand(_ command: EditorCommand, from menu: String) {
            let source = menuBar.item(withTitle: menu)?.submenu?.items.first {
                $0.representedObject as? String == command.rawValue && !$0.isAlternate
            }
            if let item = source?.copy() as? NSMenuItem { mix.addItem(item) }
        }
        copyCommand(.editMasterChain, from: "Effects")
        if let gain = menuBar.item(withTitle: "Tracks")?.submenu?.item(withTitle: "Master Gain")?.copy() as? NSMenuItem {
            mix.addItem(gain)
        }
        copyCommand(.checkProjectPlugins, from: "Tracks")
        copyCommand(.exportSound, from: "File")
        return mix.items.isEmpty ? nil : mix
    }

    static func append(to controls: inout [Action], in window: NSWindow, scope: String) {
        // Both former sheets ended with Done. Back to Editor has the
        // same effect, keeping the docked inspector available.
        if let back = controls.first(where: { $0.target == control("inspector.return") }) {
            for (id, owner) in [("status", TrackStatusView.title), ("editTarget", EditTargetSheet.scope)] {
                let check = id == "status" ? "status.tracks" : "editTarget.ripple"
                let action = id == "status" ? "Focus" : "Activate"
                guard controls.contains(where: {
                    $0.target == ShortcutTarget(kind: "control", context: owner, name: check, action: action)
                }) else { continue }
                let done = ShortcutTarget(kind: "control", context: owner, name: id + ".done", action: "Activate", label: "Back to Editor")
                controls.append(.init(target: done, enabled: back.enabled, perform: back.perform))
            }
        }
        guard scope == "Waveform" || scope == "Multitrack" else { return }
        func control(_ name: String, title: String? = nil) -> ShortcutTarget {
            ShortcutTarget(kind: "control", context: scope, name: name, action: "Activate", label: title)
        }
        // Older multichannel buttons used the changing list of selected
        // channels as their name. Keep the old key working for that list,
        // even when the rest of the selection controls are hidden.
        if scope == "Waveform",
           let sound = (window.windowController?.document as? SoundDocument)?.session,
           sound.clip.channelCount > 2,
           let index = controls.firstIndex(where: { $0.target == control("waveform.editChannels") }) {
            controls[index].previousTarget = control(sound.channelSummary)
        }
        let menu = control("editTarget.selection", title: "Selection")
        func popup(_ path: [String], target: ShortcutTarget) -> Action {
            Action(target: target) { [weak window] in
                guard let window, window.isKeyWindow, window.attachedSheet == nil, let content = window.contentView else { return false }
                // Resolve the native menu at the instant of activation.
                // The application may have rebuilt it after changing layouts.
                guard let bar = NSApp.mainMenu else { return false }
                let source: NSMenu?
                if path == ["Mix"] {
                    source = mixMenu(in: bar)
                } else {
                    var current: NSMenu? = bar
                    for title in path { current = current?.item(withTitle: title)?.submenu }
                    source = current?.copy() as? NSMenu
                }
                guard let menu = source else { return false }
                menu.update()
                return menu.popUp(positioning: nil, at: NSPoint(x: 12, y: content.bounds.midY), in: content)
            }
        }
        let selection = popup(["Edit", "Selection"], target: menu)
        controls.append(selection)
        if scope == "Multitrack" {
            controls.append(popup(["Tracks"], target: control("waveform", title: "Tracks")))
            controls.append(popup(["File", "Import"], target: control("waveform.badge.plus", title: "Import")))
            controls.append(popup(["Mix"], target: control("Mix", title: "Mix")))
            controls.append(popup(["View"], target: control("layout.projectMore", title: "View")))
            for (id, visible) in [("layout.expandProject", true), ("layout.collapseProject", false)] {
                let name = (visible ? "Show" : "Hide") + " Toolbar"
                controls.append(Action(target: control(id, title: name), enabled: window.toolbar?.isVisible == !visible) { [weak window] in
                    guard let bar = window?.toolbar, bar.isVisible != visible else { return false }
                    bar.isVisible = visible
                    return true
                })
            }
            for identifier in ["Selection", "timeline.editTarget"] {
                controls.append(Action(target: menu, previousTarget: control(identifier),
                                       enabled: selection.enabled, perform: selection.perform))
            }
        }

        guard let document = window.windowController?.document as? NSDocument else { return }
        let target: SelectionEndsTarget
        if let session = document.activeTimeline { target = .project(session) }
        else if let session = (document as? SoundDocument)?.session { target = .waveform(session) }
        else { return }
        guard target.windowControlIsVisible(.toggleSelectionControls) else { return }

        var commands: [EditorCommand] = [.selectionEnds, .compareEdit, .readLength, .playSelection, .previewCut]
        if case .waveform = target { commands.append(.togglePreviewRangeTool) }
        for command in commands {
            let previous = control("editor.selectionControls › " + command.rawValue, title: command.title)
            // Draw Preview Range remains a real toggle while active.
            guard !controls.contains(where: { $0.target == previous }) else { continue }
            controls.append(Action(target: previous, enabled: target.canPerform(command)) { [weak window] in
                guard let window, window === target.editorWindow, window.attachedSheet == nil,
                      target.windowControlIsVisible(.toggleSelectionControls), target.canPerform(command) else { return false }
                target.perform(command)
                return true
            })
        }
    }
}
