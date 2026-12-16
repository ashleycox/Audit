import AppKit
import Observation

@MainActor @Observable
final class InterfaceShortcuts: NSObject {
    static let shared = InterfaceShortcuts()
    let explorer = ShortcutExplorer()
    private(set) var known: Set<ShortcutTarget> = []
    private final class MenuEquivalent {
        let key: String
        let modifiers: NSEvent.ModifierFlags
        init(_ item: NSMenuItem) { key = item.keyEquivalent; modifiers = item.keyEquivalentModifierMask }
    }

    private let menuDefaults = NSMapTable<NSMenuItem, MenuEquivalent>.weakToStrongObjects()
    private let menuOwners = NSMapTable<NSMenu, NSString>.weakToStrongObjects()
    @ObservationIgnored private weak var nudgeReceiver: ReviewNudgeSurface.Receiver?
    @ObservationIgnored private var nudgeKey: UInt16?
    private weak var trackingMenu: NSMenu?

    struct Action {
        let target: ShortcutTarget
        var previousTarget: ShortcutTarget?
        var legacyContextAlias = false
        var enabled = true
        var disabledHelp: String?
        var focused = false
        let perform: @MainActor () -> Bool
    }

    /// Exploring a key must describe the same control the key would operate.
    /// A direct match takes precedence over an older preset's alias.
    static func match(_ candidates: [ShortcutTarget], in actions: [Action]) -> Action? {
        actions.first(where: { candidates.contains($0.target) }) ??
            actions.first(where: { $0.previousTarget.map(candidates.contains) == true })
    }

    func install() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(enteredWindow(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(leavingWindow(_:)), name: NSWindow.didResignKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(closingWindow(_:)), name: NSWindow.willCloseNotification, object: nil)
        center.addObserver(self, selector: #selector(leavingApplication(_:)), name: NSApplication.willResignActiveNotification, object: NSApp)
        center.addObserver(self, selector: #selector(tracking(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(endTracking(_:)), name: NSMenu.didEndTrackingNotification, object: nil)
        discoverOpenWindows()
    }

    @objc private func enteredWindow(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        Task { @MainActor [weak window] in
            guard let window, window.isVisible else { return }
            remember(controls(in: window))
        }
    }

    @objc private func leavingWindow(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        cancelHeldKeys(in: window)
        if window.isVisible { remember(controls(in: window)) }
    }

    @objc private func closingWindow(_ notification: Notification) { cancelHeldKeys(in: notification.object as? NSWindow) }

    @objc private func leavingApplication(_ notification: Notification) { cancelHeldKeys(in: NSApp.keyWindow) }

    private func cancelHeldKeys(in window: NSWindow?) {
        explorer.lostFocus()
        if nudgeReceiver?.window === window {
            nudgeReceiver = nil
            nudgeKey = nil
        }
        (window?.firstResponder as? any EditorKeyTarget)?.heldShortcutKeys.cancel()
    }

    @objc private func tracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        cancelHeldKeys(in: NSApp.keyWindow)
        var ownerName: String? = menu.supermenu == nil && !isMainMenu(menu) ? "Application" : nil
        if ownerName != nil, let owner = NSApp.currentEvent?.window ?? NSApp.keyWindow {
            var name = context(for: owner)
            if let event = NSApp.currentEvent, event.window === owner, [.leftMouseDown, .rightMouseDown, .leftMouseUp, .rightMouseUp].contains(event.type) {
                let screen = owner.convertPoint(toScreen: event.locationInWindow)
                if let element = owner.accessibilityHitTest(screen) {
                    let title = ["AXIdentifier", "AXDescription", "AXTitle"].lazy.map { AUditControlString(element, $0) }.first { !$0.isEmpty }
                    if let title { name += " › " + title }
                }
            }
            ownerName = name
        }
        beginTracking(menu, owner: ownerName)
    }

    func beginTracking(_ menu: NSMenu, owner: String?, store: ShortcutStore = .shared) {
        HelpTags.apply(to: menu, timeline: (NSApp.keyWindow?.windowController?.document as? NSDocument)?.activeTimeline)
        trackingMenu = menu
        if let owner { menuOwners.setObject(owner as NSString, forKey: menu) }
        let path = menuPath(menu)
        let kind = menuKind(menu)
        let actions = menuActions(in: menu, path: path, kind: kind)
        let targets = Set(actions.map(\.target))
        store.recognizeContextMenus(targets.union(actions.compactMap(\.previousTarget)))
        register(Set(actions.filter { !$0.legacyContextAlias }.map(\.target)))
        updateContextEquivalents(menu, path: path, kind: kind, store: store)
    }

    @objc private func endTracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        var ancestor = trackingMenu
        while let current = ancestor {
            if current === menu { trackingMenu = menu.supermenu; return }
            ancestor = current.supermenu
        }
    }

    func discoverOpenWindows() {
        for window in NSApp.windows where window.isVisible { remember(controls(in: window)) }
        if let main = NSApp.mainMenu { remember(menuActions(in: main, path: [])) }
    }

    private func remember(_ actions: [Action]) { register(Set(actions.map(\.target))) }

    // Remember portable identities for the shortcuts browser. A remembered entry is only
    // actionable when the router finds an enabled match in the current window or menu.
    func replaceRegistered(_ old: Set<ShortcutTarget>, with new: Set<ShortcutTarget>) {
        known.subtract(old)
        known.formUnion(new)
    }

    func register(_ items: Set<ShortcutTarget>) {
        if !items.isSubset(of: known) { known.formUnion(items) }
    }

    /// Resolve only bindings present in this preset. Ordinary typing and unassigned keys do no tree traversal.
    func handle(_ event: NSEvent, store: ShortcutStore = .shared, keyWindow: NSWindow? = NSApp.keyWindow,
                performCommand: ((EditorCommand) -> Bool)? = nil) -> Bool {
        let window = event.window ?? keyWindow
        if explorer.active {
            return explorer.handle(event, window: window?.attachedSheet ?? window, store: store, router: self,
                                   menus: ApplicationActions.auxiliaryMenus)
        }
        if event.type == .keyUp, nudgeKey == event.keyCode {
            defer { nudgeKey = nil; nudgeReceiver = nil }
            if let receiver = nudgeReceiver, receiver.window === window, window === keyWindow {
                receiver.replay?()
            }
            return true
        }
        // Only the key editor can start a held playback gesture. A sheet, modal window or
        // tracked menu redirects keyboard input before it reaches the editor.
        if let editor = window?.firstResponder as? any EditorKeyTarget, window === keyWindow,
           window?.sheetParent == nil, window?.attachedSheet == nil, NSApp.modalWindow == nil, trackingMenu == nil,
           editor.heldShortcutKeys.handle(event, store: store, session: editor.session, dispatchSingle: { down in
               if !handleSingleKey(down, store: store, window: window, keyWindow: keyWindow, performCommand: performCommand) {
                   editor.keyDown(with: down)
               }
           }) { return true }
        return handleSingleKey(event, store: store, window: window, keyWindow: keyWindow, performCommand: performCommand)
    }

    private func handleSingleKey(_ event: NSEvent, store: ShortcutStore, window: NSWindow?, keyWindow: NSWindow?,
                                 performCommand: ((EditorCommand) -> Bool)?) -> Bool {
        if let recorder = window?.firstResponder as? ShortcutCapture.CaptureButton, recorder.record(event) { return true }
        guard let chord = ShortcutChord(event: event) else { return false }
        guard !ShortcutStore.isReserved(chord) else { return false }
        let candidates = store.matchingTargets(for: chord, event: event)
        guard !candidates.isEmpty else { return false }
        let text = window?.firstResponder as? NSTextView
        // Let the input method finish composition and preserve chords used for native text
        // editing. Application bindings can resume when those protections no longer apply.
        if text?.hasMarkedText() == true { return false }
        if text != nil && !chord.availableDuringTextEntry { return false }
        var actions: [Action] = []
        // Restrict matching to the sheet when it owns the active surface. Skip control discovery if
        // there are no candidates in that sheet's scope.
        if let activeWindow = window?.attachedSheet ?? window,
           candidates.contains(where: { $0.routesInScope(context(for: activeWindow)) }) {
            if event.type == .keyDown, activeWindow === keyWindow, trackingMenu == nil,
               let command = ReviewNudge.allCases.first(where: { candidates.contains($0.target) }),
               let receiver = ReviewNudgeSurface.Receiver.find(in: activeWindow.contentView) {
                if receiver.step?(command) == true {
                    nudgeKey = event.keyCode
                    nudgeReceiver = receiver
                }
                return true
            }
            if let settings = activeWindow.windowController as? SettingsWindowController {
                let scope = context(for: activeWindow)
                for target in candidates where target.applies(toScope: scope) && SettingsControlShortcuts.destinations[target] != nil {
                    // Opening a setting works independently of its row being
                    // visible in the current search. Never repeat navigation.
                    return event.isARepeat || SettingsControlShortcuts.reveal(target, in: settings.navigation)
                }
            }
            actions += controls(in: activeWindow)
        }
        if candidates.contains(where: \.isMenuAction) {
            if window != nil, let menu = trackingMenu { actions += menuActions(in: menu, path: menuPath(menu)) }
            if let main = NSApp.mainMenu, window?.sheetParent == nil, window?.attachedSheet == nil, NSApp.modalWindow == nil {
                actions += menuActions(in: main, path: [])
            }
        }
        // Look for the current portable identifier before accepting its migration alias.
        // Repeated key-downs do not activate interface controls repeatedly.
        if let action = Self.match(candidates, in: actions) {
            if event.isARepeat { return true }
            _ = action.perform()
            return true
        }
        if let command = candidates.compactMap({ EditorCommand(rawValue: $0.id) }).first {
            // Use the track or waveform under an open context menu, even if another track has keyboard focus.
            if window != nil, let menu = trackingMenu, !isMainMenu(menu),
               let item = menu.items.first(where: { !$0.isHidden && EditorCommand.menuCommand(for: $0) == command }) {
                menu.update()
                if item.isEnabled && (!event.isARepeat || command.allowsRepeat) {
                    menu.cancelTrackingWithoutAnimation()
                    menu.performActionForItem(at: menu.index(of: item))
                }
                return true
            }
            if command.managesRelatedWindows {
                guard let window, window === keyWindow, trackingMenu == nil,
                      RelatedDocumentWindows.shared.canPerform(command, from: window) else { return false }
                return event.isARepeat || RelatedDocumentWindows.shared.perform(command, from: window)
            }
            if command.routesEditorFocus {
                guard let editor = window as? DocumentWindow, editor === keyWindow,
                      trackingMenu == nil, editor.focusRoute.canPerform(command) else { return false }
                return event.isARepeat || editor.focusRoute.perform(command)
            }
            guard !(window?.firstResponder is any EditorKeyTarget),
                  window?.sheetParent == nil, window?.attachedSheet == nil, window == keyWindow,
                  NSApp.modalWindow == nil,
                  (text == nil && window != nil) || !command.requiresEditorForShortcut else { return false }
            guard !command.requiresEditorForShortcut || chord.isFunctionKey ||
                    !chord.modifiers.intersection([.control, .command, .option]).isEmpty else { return false }
            if event.isARepeat && !command.allowsRepeat { return true }
            if let performCommand { return performCommand(command) }
            return ApplicationActions.auxiliaryMenus?.performShortcut(command, inputEvent: event) ?? false
        }
        return false
    }

    private func menuPath(_ menu: NSMenu) -> [String] {
        if menu === NSApp.mainMenu { return [] }
        if let parent = menu.supermenu { return menuPath(parent) + [menu.title] }
        let prefix = menuOwners.object(forKey: menu).map { [String($0)] } ?? []
        return prefix + [menu.title.isEmpty ? "Context Menu" : menu.title]
    }

    private func menuKind(_ menu: NSMenu) -> String {
        var root = menu
        while let parent = root.supermenu { root = parent }
        guard menuOwners.object(forKey: root) != nil else { return "menu" }
        return ShortcutTarget.contextMenuKind(rootPath: menuPath(root))
    }

    private func portableMenuName(_ item: NSMenuItem) -> String {
        if let chord = item.representedObject as? ShortcutChord { return chord.label }
        // Analysis markers are now inserted immediately. Keep old menu
        // bindings after removing the confirmation and its ellipsis.
        if item.title == "Add All Shown" { return "Add All Shown…" }
        let identifier = AUditControlString(item, "AXIdentifier")
        if identifier.hasPrefix(ShortcutTarget.stableMenuChoiceMarker) { return identifier }
        return item.title
    }

    private func presetChoice(_ item: NSMenuItem) -> ShortcutTarget? {
        let id = AUditControlString(item, "AXIdentifier")
        guard id.hasPrefix(ShortcutTarget.presetChoiceMarker) else { return nil }
        return ShortcutTarget(id: String(id.dropFirst(ShortcutTarget.presetChoiceMarker.count)))
    }

    private func contextChoices(for item: NSMenuItem, path: [String], kind: String) -> [ShortcutTarget] {
        let context = path.joined(separator: " › ")
        let name = portableMenuName(item)
        let names = [name] + (EditorCommand.contextMenuCommand(for: item)?.previousContextMenuTitles(for: name) ?? [])
        return names.map { ShortcutTarget(kind: kind, context: context, name: $0, action: "Choose", label: item.title) }
    }

    private func updateContextEquivalents(_ menu: NSMenu, path: [String], kind: String, store: ShortcutStore) {
        guard !isMainMenu(menu) else { return }
        for item in menu.items where !item.isSeparatorItem {
            let targets: [ShortcutTarget]
            if let child = item.submenu {
                let title = item.title.isEmpty ? child.title : item.title
                targets = [ShortcutTarget(kind: kind, context: path.joined(separator: " › "), name: title, action: "Open Menu")]
                updateContextEquivalents(child, path: path + [title], kind: kind, store: store)
            } else if let command = EditorCommand.menuCommand(for: item) {
                targets = (EditorCommand.contextMenuCommand(for: item) == nil ? [] : contextChoices(for: item, path: path, kind: kind)) + [ShortcutTarget(command)]
            } else {
                targets = contextChoices(for: item, path: path, kind: kind)
            }
            let chords = (presetChoice(item).map(store.shortcuts(for:)) ?? []) + targets.flatMap(store.availableShortcuts(for:))
            if let chord = chords.first(where: { $0.heldKey == nil && !ShortcutStore.isReserved($0) }) {
                if menuDefaults.object(forKey: item) == nil { menuDefaults.setObject(MenuEquivalent(item), forKey: item) }
                item.keyEquivalent = chord.menuKey
                item.keyEquivalentModifierMask = chord.modifierFlags
            } else if let original = menuDefaults.object(forKey: item) {
                item.keyEquivalent = original.key
                item.keyEquivalentModifierMask = original.modifiers
                menuDefaults.removeObject(forKey: item)
            }
        }
    }

    private func isMainMenu(_ menu: NSMenu) -> Bool {
        if menu === NSApp.mainMenu { return true }
        return menu.supermenu.map(isMainMenu) ?? false
    }

    func menuActions(in menu: NSMenu, path: [String], kind inheritedKind: String? = nil) -> [Action] {
        let kind = inheritedKind ?? menuKind(menu)
        var result: [Action] = []
        for item in menu.items where !item.isSeparatorItem && !item.isHidden {
            if let child = item.submenu {
                let title = item.title.isEmpty ? child.title : item.title
                if !title.isEmpty {
                    let target = item.representedObject as? ShortcutTarget ?? ShortcutTarget(kind: kind, context: path.isEmpty ? "Menu Bar" : path.joined(separator: " › "), name: title, action: "Open Menu")
                    result.append(submenuAction(item, in: menu, target: target))
                }
                result += menuActions(in: child, path: path + [title], kind: kind)
            } else if item.action != nil, (item.representedObject as? String).flatMap(EditorCommand.init(rawValue:)) == nil,
                      !item.title.isEmpty {
                let choices = (item.representedObject as? NativeMenuShortcut).map { [$0.target] } ?? contextChoices(for: item, path: path, kind: kind)
                let title = item.title, action = item.action, identifier = item.identifier
                let choice = presetChoice(item)
                let legacy = EditorCommand.contextMenuCommand(for: item) != nil
                for target in choices {
                    result.append(Action(target: choice ?? target, previousTarget: choice == nil ? nil : target, legacyContextAlias: legacy) { [weak menu] in
                        guard let menu else { return false }
                        menu.update()
                        guard let index = menu.items.firstIndex(where: {
                            $0.title == title && $0.action == action && $0.identifier == identifier && $0.isEnabled && !$0.isHidden
                        }) else { return false }
                        menu.performActionForItem(at: index)
                        return true
                    })
                }
            }
        }
        return result
    }

    private func submenuAction(_ item: NSMenuItem, in menu: NSMenu, target: ShortcutTarget, control: NSControl? = nil) -> Action {
        let title = item.title, submenuTitle = item.submenu?.title, identifier = item.identifier
        let needsControl = control != nil
        return Action(target: target) { [weak menu, weak control] in
            guard let menu else { return false }
            if needsControl {
                guard let control, control.isEnabled, control.window != nil, !control.isHiddenOrHasHiddenAncestor else { return false }
            }
            // AppKit calls the delegate before opening a menu. NSMenu.update() alone skips that step.
            if let menus = menu.delegate as? ApplicationMenus {
                var ancestor = menu
                while let parent = ancestor.supermenu, parent.delegate === menus { ancestor = parent }
                menus.menuNeedsUpdate(ancestor)
            }
            menu.update()
            guard let current = menu.items.first(where: { $0.title == title && $0.identifier == identifier && $0.submenu?.title == submenuTitle }),
                  current.isEnabled, !current.isHidden, let submenu = current.submenu else { return false }
            if AUditActivateControl(current, #selector(NSAccessibilityProtocol.accessibilityPerformPress)) { return true }
            let anchor = control ?? NSApp.keyWindow?.contentView
            let location = anchor.map { NSPoint(x: $0.bounds.minX, y: $0.isFlipped ? $0.bounds.minY : $0.bounds.maxY) } ?? NSEvent.mouseLocation
            submenu.popUp(positioning: nil, at: location, in: anchor)
            return true
        }
    }

    func controls(in window: NSWindow) -> [Action] {
        // Prefer the real control if its disclosure is currently animating.
        visibleControls(in: window) + ShortcutDisclosure.actions(in: window, scope: context(for: window))
    }

    func visibleControls(in window: NSWindow) -> [Action] {
        var result: [Action] = []
        var visited: [ObjectIdentifier: AnyObject] = [:]
        var occurrences: [String: Int] = [:]
        let scope = context(for: window)
        result = ShortcutFocus.actions(in: window, scope: scope)
        result += ShortcutAction.actions(in: window, scope: scope)
        let catalogueFrames = ShortcutCatalogueMarker.frames(in: window)
        var nativeControls = Set<ObjectIdentifier>()
        let settings = window.windowController as? SettingsWindowController
        if let settings { result += settings.navigationActions(scope: scope) }
        if scope == SettingsReviewView.scope { result += SettingsComparisonRows.actions(in: window) }
        func visit(_ element: AnyObject, group: String, insideTracks: Bool = false) {
            let identity = ObjectIdentifier(element)
            guard visited[identity] == nil else { return }
            visited[identity] = element
            let role = AUditControlString(element, "AXRole")
            // The native track list vends a row and a cell around each
            // header and lane. Only the list and the controls inside it
            // have independent actions. Avoid transient “Row (2)” and
            // “Cell (2)” bindings as tracks scroll through the viewport.
            if insideTracks, role == "AXRow" || role == "AXCell" {
                for child in AUditControlChildren(element) {
                    visit(child as AnyObject, group: group, insideTracks: true)
                }
                return
            }
            let nativeControl = element as? NSControl ?? (element as? NSCell)?.controlView as? NSControl
            let label = ["AXDescription", "AXTitle", "AXPlaceholderValue"].lazy.map { AUditControlString(element, $0) }.first { !$0.isEmpty } ?? ""
            // Keep the original label for binding identity. A menu's image
            // can supply a generic description such as “More”, while its
            // attributed title carries the actual name of the menu.
            let menuTitle = role == "AXMenuButton" ? AUditControlTitle(element) : ""
            let displayLabel = menuTitle.isEmpty ? label : menuTitle
            // The settings toolbar has explicit targets, including items that AppKit
            // moves into its overflow menu. Do not also register their transient AX names.
            if settings != nil, role == "AXToolbar" { return }
            // Native scroll arrows and pages are implementation details
            // of the table. Keep them out of the app shortcut catalogue
            // without changing what the system exposes to VoiceOver.
            if role == "AXScrollBar", settings != nil || scope == SettingsReviewView.scope { return }
            var identifier: String
            if let cell = element as? NSCell, let nativeControl, nativeControl.cell === cell {
                let ownerID = AUditControlString(nativeControl, "AXIdentifier")
                identifier = ownerID.isEmpty ? AUditControlString(element, "AXIdentifier") : ownerID
            } else { identifier = AUditControlString(element, "AXIdentifier") }
            if identifier.isEmpty, ["AXTextField", "AXTextArea", "AXOutline", "AXTable"].contains(role),
               let field = ShortcutFieldMarker.identifier(for: element, in: window) {
                identifier = field
            }
            let subrole = AUditControlString(element, "AXSubrole")
            let fallback = subrole.isEmpty ? role : subrole
            let name = !identifier.isEmpty ? identifier : (!label.isEmpty ? label : String(fallback.dropFirst(2)))
            // Transport layout and track-header containers can change with presentation. Do
            // not incorporate those wrappers into control identities.
            let transparentGroup = identifier == "editor.transportControls" || label == "Transport controls"
                || identifier.hasPrefix("track.header.") || identifier.hasPrefix("mixer.group.")
                || identifier == "editor.timeReadout" || identifier == "editor.emptyActions"
                || ["timeline.projectControls", "timeline.trackDisplay", "timeline.overviewControls"].contains(identifier)
                || identifier.hasPrefix("timeline.folderControls.") || identifier == "inspector.panel"
            let childGroup = !transparentGroup && ["AXGroup", "AXSplitGroup", "AXRow", "AXToolbar"].contains(role) && (!identifier.isEmpty || !label.isEmpty)
                ? [group, name].filter { !$0.isEmpty }.joined(separator: " › ") : group
            let press: Set<String> = ["AXButton","AXCheckBox","AXRadioButton","AXSwitch","AXPopUpButton","AXMenuButton","AXDisclosureTriangle","AXLink","AXMenuItem","AXTabButton"]
            let adjust: Set<String> = ["AXSlider","AXIncrementor","AXScrollBar"]
            let focus: Set<String> = ["AXTextField","AXTextArea","AXComboBox","AXTable","AXOutline","AXList","AXRow","AXCell","AXLayoutArea"]
            let custom = AUditControlCustomActions(element)
            let offered = AUditAccessibilityActions(element)
            let additional = offered.filter { !["AXPress", "AXIncrement", "AXDecrement"].contains($0) }
            if let nativeControl, nativeControls.insert(ObjectIdentifier(nativeControl)).inserted,
               let menu = nativeControl.menu, !menu.items.isEmpty {
                let owner = [group, name].filter { !$0.isEmpty }.joined(separator: " › ")
                let ownerLabel = [group, displayLabel.isEmpty ? name : displayLabel].filter { !$0.isEmpty }.joined(separator: " › ")
                result += attachedMenuActions(menu, owner: owner, ownerLabel: ownerLabel, scope: scope, control: nativeControl)
            }
            let canPress = press.contains(role) || offered.contains("AXPress")
            let canAdjust = adjust.contains(role) || offered.contains("AXIncrement") || offered.contains("AXDecrement")
            let isKeyView = (element as? NSView)?.acceptsFirstResponder == true
            if canPress || canAdjust || focus.contains(role) || isKeyView || !custom.isEmpty || !additional.isEmpty {
                let base = [group, name].filter { !$0.isEmpty }.joined(separator: " › ")
                let ordinal = (occurrences[base] ?? 0) + 1
                occurrences[base] = ordinal
                let qualified = ordinal == 1 ? base : "\(base) (\(ordinal))"
                func add(_ verb: String, _ perform: @escaping @MainActor () -> Bool) {
                    let humanName = displayLabel.isEmpty ? qualified :
                        [group, displayLabel + (ordinal == 1 ? "" : " (\(ordinal))")].filter { !$0.isEmpty }.joined(separator: " › ")
                    // Some tools can open under different windows and paths. Their
                    // documented control identifiers use the tool's scope in every
                    // presentation.
                    let stableScope: String?
                    if scope == "Playback Output", identifier.hasPrefix("playbackOutput.") || identifier == PlaybackChannelMode.key {
                        stableScope = scope
                    }
                    else if identifier.hasPrefix("batchReview.") || identifier.hasPrefix("macroReview.") { stableScope = scope }
                    else if identifier.hasPrefix("status."), ["Multitrack", ProjectInspector.title].contains(scope) {
                        stableScope = TrackStatusView.title
                    }
                    else if identifier.hasPrefix("editTarget."), identifier != "editTarget.show" {
                        stableScope = EditTargetSheet.scope
                    }
                    else if identifier.hasPrefix("editTarget.") || identifier.hasPrefix("mediaReview.") || identifier.hasPrefix("timeEntry.") { stableScope = scope }
                    else if identifier.hasPrefix("compareEdit.") { stableScope = EditComparisonView.scope }
                    else if identifier.hasPrefix("clipboards.") { stableScope = EditingSheetShortcuts.clipboards }
                    else if identifier.hasPrefix("waveform.") || identifier.hasPrefix("settingReview.")
                        || identifier == "settings.categories" || identifier == "settings.matches" { stableScope = scope }
                    else if identifier.hasPrefix("inspector.") || identifier.hasPrefix("shortcuts.") || identifier.hasPrefix("search.") { stableScope = scope }
                    else if ["processing.", "effectParameter.", "batch.parameter.", "rack.parameter."].contains(where: identifier.hasPrefix) {
                        stableScope = scope
                    }
                    else if identifier.hasPrefix("generator."), scope != "AUdit Settings", scope != "Project Settings" {
                        stableScope = scope
                    }
                    else if identifier.hasPrefix("editorNotice.") { stableScope = scope }
                    else if identifier.hasPrefix("effectPeak.") || identifier.hasPrefix("meter.reset.") { stableScope = scope }
                    else if RecordingShortcutCatalogue.isStable(identifier) { stableScope = scope }
                    else if identifier.hasPrefix("takes.") { stableScope = EditingSheetShortcuts.takes }
                    else if identifier.hasPrefix("stagedEdits.") { stableScope = StagedEditsView.scope }
                    else if scope == SpeedMeasurementShortcuts.scope && identifier.hasPrefix("speedMeasurement.") {
                        stableScope = scope
                    }
                    else { stableScope = nil }
                    let target = ShortcutTarget(kind: "control", context: stableScope ?? scope,
                                                name: stableScope == nil ? qualified : identifier, action: verb,
                                                label: stableScope == nil || displayLabel.isEmpty ? humanName : displayLabel)
                    // Check enabled state when invoking the action. Discovery keeps disabled
                    // controls in the shortcut catalogue.
                    let focused = element === window.firstResponder ||
                        (AUditAttribute(element, "AXFocused") as? NSNumber)?.boolValue == true
                    let previous = EditingSheetShortcuts.previous(scope: scope, name: identifier, verb: verb)
                        ?? SettingsControlShortcuts.previous(scope: scope, name: identifier, verb: verb)
                    let enabled = AUditControlEnabled(element)
                    let help = enabled ? "" : AUditControlString(element, "AXHelp").trimmingCharacters(in: .whitespacesAndNewlines)
                    result.append(Action(target: target, previousTarget: previous, enabled: enabled,
                                         disabledHelp: help.isEmpty ? nil : help, focused: focused) {
                        AUditControlEnabled(element) && perform()
                    })
                }
                if canPress {
                    // A segmented picker in the split view can report
                    // AXPress without selecting the segment. Use the same
                    // window-specific storage as the SwiftUI selection.
                    if let settings, settings.navigation.pane == .generators,
                       let tab = GeneratorSettings.Tab.allCases.first(where: { $0.shortcutID == identifier }) {
                        add("Activate") { [weak settings] in
                            guard let model = settings?.navigation, model.pane == .generators else { return false }
                            model.defaults.set(tab.rawValue, forKey: GeneratorSettings.Tab.preference)
                            return true
                        }
                    } else {
                        add("Activate") { AUditActivateControl(element, #selector(NSAccessibilityProtocol.accessibilityPerformPress)) }
                    }
                }
                if canAdjust {
                    add("Increase") { AUditActivateControl(element, #selector(NSAccessibilityProtocol.accessibilityPerformIncrement)) }
                    add("Decrease") { AUditActivateControl(element, #selector(NSAccessibilityProtocol.accessibilityPerformDecrement)) }
                }
                for action in additional {
                    let verb = NSAccessibility.Action(rawValue: action)
                    add(verb.description ?? String(action.dropFirst(2))) {
                        AUditPerformAccessibilityAction(element, action)
                    }
                }
                for action in custom { add(action.name) { AUditInvokeCustomAction(action) } }
                if focus.contains(role) || adjust.contains(role) || isKeyView {
                    add("Focus") { Self.focus(element, in: window) }
                }
            }
            // The records of the shortcut catalogue are data; indexing them again recursively
            // would create a new command for each previously discovered command on every refresh.
            if ["shortcutCatalogue", "settingReview.settings", "settings.categories", "settings.matches"].contains(identifier) { return }
            if let outline = element as? NSOutlineView, let scroll = outline.enclosingScrollView {
                let viewport = scroll.convert(scroll.bounds, to: nil)
                if catalogueFrames.contains(where: { $0.intersects(viewport) }) { return }
            }
            for child in AUditControlChildren(element) {
                visit(child as AnyObject, group: childGroup, insideTracks: identifier == "timeline.trackList")
            }
        }
        visit(window, group: "")
        // Window-level accessibility flattens native views. A hosting controller
        // can also vend virtual controls directly from its content view.
        if let content = window.contentView {
            for child in AUditControlChildren(content) { visit(child as AnyObject, group: "") }
        }
        SelectionActionAliases.append(to: &result, in: window, scope: scope)
        return result
    }

    /// AppKit pop-up choices and attached context menus can be invoked with their menus closed.
    private func attachedMenuActions(_ menu: NSMenu, owner: String, ownerLabel: String, scope: String, control: NSControl) -> [Action] {
        var result: [Action] = []
        var occurrences: [String: Int] = [:]
        for item in menu.items where !item.isSeparatorItem && !item.isHidden && !item.title.isEmpty {
            let ordinal = occurrences[item.title, default: 0]
            occurrences[item.title] = ordinal + 1
            let suffix = ordinal > 0 ? " (\(ordinal + 1))" : ""
            let name = owner + " › " + portableMenuName(item) + suffix
            let label = ownerLabel + " › " + item.title + suffix
            if let submenu = item.submenu {
                let target = ShortcutTarget(kind: "control", context: scope, name: name, action: "Open Menu", label: label)
                result.append(submenuAction(item, in: menu, target: target, control: control))
                result += attachedMenuActions(submenu, owner: name, ownerLabel: label, scope: scope, control: control)
                continue
            }
            let target = ShortcutTarget(kind: "control", context: scope, name: name, action: "Choose", label: label)
            let title = item.title, selector = item.action
            result.append(Action(target: target) { [weak menu, weak control] in
                guard let control, let menu, control.isEnabled, control.window != nil, !control.isHiddenOrHasHiddenAncestor else { return false }
                menu.update()
                let matches = menu.items.filter { $0.title == title && $0.action == selector && !$0.isHidden }
                guard matches.indices.contains(ordinal), matches[ordinal].isEnabled else { return false }
                let current = matches[ordinal]
                if let popup = control as? NSPopUpButton, !popup.pullsDown, popup.menu === menu {
                    popup.select(current)
                    if let action = popup.action { return popup.sendAction(action, to: popup.target) }
                }
                guard current.action != nil else { return false }
                menu.performActionForItem(at: menu.index(of: current))
                return true
            })
        }
        return result
    }

    static func focus(_ element: AnyObject, in window: NSWindow) -> Bool {
        // A text control owns a separate field editor. Asking AppKit to make
        // its owner first responder again ends composition, flushes pending
        // text checking and can discard an in-progress selection.
        if element === window.firstResponder { return true }
        let owner = (element as? NSCell)?.controlView ?? element as? NSView
        if let control = owner as? NSControl, let editor = control.currentEditor(),
           editor === window.firstResponder { return true }
        if let cell = element as? NSCell, let control = cell.controlView, control.acceptsFirstResponder {
            return window.makeFirstResponder(control)
        }
        if let view = element as? NSView, view.acceptsFirstResponder { return window.makeFirstResponder(view) }
        if AUditFocusControl(element) { return true }
        // SwiftUI may vend a virtual field with a separate native text view.
        guard let content = window.contentView else { return false }
        let frame = window.convertFromScreen(AUditControlFrame(element))
        let point = content.convert(NSPoint(x: frame.midX, y: frame.midY), from: nil)
        var hit = content.hitTest(point)
        while let view = hit {
            if (view is NSText || view is NSControl) && view.acceptsFirstResponder {
                return window.makeFirstResponder(view)
            }
            hit = view.superview
        }
        return false
    }

    func context(for window: NSWindow) -> String {
        if (window.windowController?.document as? NSDocument)?.activeTimeline != nil { return "Multitrack" }
        if window.windowController?.document is SoundDocument { return "Waveform" }
        if window.windowController?.document is TimelineDocument { return "Multitrack" }
        if let id = window.identifier?.rawValue, id.hasPrefix("AUdit.Surface.") { return String(id.dropFirst("AUdit.Surface.".count)) }
        if !window.title.isEmpty { return window.title }
        if let id = window.identifier?.rawValue, !id.isEmpty { return id }
        if let parent = window.sheetParent { return "\(context(for: parent)) sheet" }
        return "Panel"
    }
}
