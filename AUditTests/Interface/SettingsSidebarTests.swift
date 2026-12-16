import AppKit
import Testing
@testable import AUdit

/// Exercise the native table and toolbar rather than activating synthetic
/// shortcut targets. No test orders a window on screen.
@MainActor struct SettingsSidebarTests {
    private func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for child in view.subviews {
            if let table = table(in: child) { return table }
        }
        return nil
    }

    @Test(arguments: [false, true])
    func nativeCategorySelectionAndToolbarSearchStayInThisWindow(project: Bool) async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let preferences = project ? ProjectPreferences(application: defaults, suite: domain) : nil
        let controller = SettingsWindowController(defaults: preferences?.defaults ?? defaults, project: preferences)
        defer { controller.close() }
        let window = try #require(controller.window)
        let model = controller.navigation
        let split = try #require(window.contentViewController as? NSSplitViewController)
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(window.contentMinSize)
        split.view.layoutSubtreeIfNeeded()
        await Task.yield()
        let sidebar = try #require(split.splitViewItems.first?.viewController.view)
        let list = try #require(table(in: sidebar))
        #expect(list.numberOfRows == model.categories.count)
        #expect(InterfaceShortcuts().controls(in: window).contains {
            $0.target.controlName == "settings.categories" && $0.target.controlAction == "Focus"
        })
        #expect(model.categories.contains(.shortcuts) == !project)
        let row = try #require(model.categories.firstIndex(of: .general))
        list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        await Task.yield()
        await model.revealTask?.value
        #expect(model.pane == .general)
        #expect(defaults.string(forKey: "lastSettingsPane") == (project ? nil : "general"))
        if !project, ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil {
            window.setContentSize(.init(width: 920, height: 660))
            try captureQualityWindow(window, name: "settings-general", appearance: .aqua)
            window.setContentSize(window.contentMinSize)
        }
        let bar = try #require(window.toolbar)
        #expect(bar.items.contains { $0.itemIdentifier.rawValue == "settingReview.transfer" } == project)
        let search = try #require(bar.items.compactMap { $0.view as? NSSearchField }.first)
        #expect(!search.isHiddenOrHasHiddenAncestor)
        #expect(controller.settingsToolbar.focusSearch())
        let editor = try #require(search.currentEditor() as? NSTextView)
        // Exercise a long result set before narrowing it to one setting.
        editor.insertText("a", replacementRange: editor.selectedRange())
        await Task.yield()
        split.view.layoutSubtreeIfNeeded()
        let matches = try #require(table(in: sidebar))
        #expect(matches.numberOfRows == model.results.count)
        #expect(InterfaceShortcuts().controls(in: window).contains {
            $0.target.controlName == "settings.matches" && $0.target.controlAction == "Focus"
        })
        editor.insertText("scratch folder", replacementRange: NSRange(location: 0, length: 1))
        #expect(model.query == "scratch folder")
        split.view.layoutSubtreeIfNeeded()
        await Task.yield()
        #expect(model.results.contains { $0.key == "scratchFolder" })
        model.query = ""
        #expect(search.stringValue.isEmpty)
        #expect(model.pane == .general)
        #expect(!window.isVisible)
    }

    @Test(arguments: [false, true])
    func replacingANarrowSearchKeepsTypingInTheField(project: Bool) async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let preferences = project ? ProjectPreferences(application: defaults, suite: domain) : nil
        let controller = SettingsWindowController(defaults: preferences?.defaults ?? defaults, project: preferences)
        defer { controller.close() }
        let window = try #require(controller.window)
        let model = controller.navigation
        let split = try #require(window.contentViewController as? NSSplitViewController)
        let sidebar = try #require(split.splitViewItems.first?.viewController.view)
        window.setContentSize(window.contentMinSize)
        split.view.layoutSubtreeIfNeeded()
        try #require(controller.settingsToolbar.focusSearch())
        let editor = try #require(window.firstResponder as? NSTextView)

        // Replace a short list with a broad match, then type the rest of the
        // query without waiting between keys. Lay out the broad result while
        // it is still on screen to exercise the table's variable row heights.
        editor.insertText("rewind", replacementRange: editor.selectedRange())
        split.view.layoutSubtreeIfNeeded()
        let narrow = try #require(table(in: sidebar))
        try #require(narrow.numberOfRows == model.results.count && narrow.numberOfRows > 0)
        let initialCount = narrow.numberOfRows
        editor.selectAll(nil)
        editor.insertText("r", replacementRange: editor.selectedRange())
        split.view.layoutSubtreeIfNeeded()
        let broad = try #require(table(in: sidebar))
        #expect(broad.numberOfRows == model.results.count)
        #expect(broad.numberOfRows > initialCount)
        #expect(broad.rows(in: broad.visibleRect).location == 0)
        for letter in "ewind" {
            editor.insertText(String(letter), replacementRange: editor.selectedRange())
        }
        editor.deleteBackward(nil)
        await Task.yield()
        split.view.layoutSubtreeIfNeeded()
        #expect(window.firstResponder === editor)
        #expect(editor.string == "rewin")
        #expect(model.query == "rewin")
        #expect(table(in: sidebar)?.numberOfRows == model.results.count)
        #expect(!window.isVisible)
    }

    @Test func shortcutsAndSettingsSearchHaveDistinctNamesInTheSameWindow() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(SettingsPane.shortcuts.rawValue, forKey: "lastSettingsPane")
        defer { defaults.removePersistentDomain(forName: domain) }
        let controller = SettingsWindowController(defaults: defaults)
        defer { controller.close() }
        let window = try #require(controller.window)
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()

        // Inspect the fields AppKit actually vends. A toolbar's search
        // cell can have a different label from the NSSearchField itself.
        var queue: [AnyObject] = [window]
        var seen: [ObjectIdentifier: AnyObject] = [:]
        var fields = [String]()
        while let item = queue.popLast() {
            let key = ObjectIdentifier(item)
            guard seen[key] == nil else { continue }
            seen[key] = item
            switch AUditControlString(item, "AXRole") {
            case "AXTextField":
                fields.append(AUditControlString(item, "AXDescription"))
            case "AXTable", "AXOutline":
                continue
            default:
                queue.append(contentsOf: AUditControlChildren(item).map { $0 as AnyObject })
            }
        }
        #expect(fields.sorted() == ["Search commands or shortcuts", "Search settings"])
        let command = ShortcutTarget(kind: "control", context: "AUdit Settings", name: "Search commands or shortcuts", action: "Focus")
        #expect(InterfaceShortcuts().controls(in: window).contains { $0.target == command && $0.enabled })
        #expect(!window.isVisible)
    }

    @Test func lastCategoryStaysVisibleAtMinimumHeightAndAfterClearingSearch() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(SettingsPane.shortcuts.rawValue, forKey: "lastSettingsPane")
        let controller = SettingsWindowController(defaults: defaults)
        defer { controller.close() }
        let window = try #require(controller.window)
        let model = controller.navigation
        let split = try #require(window.contentViewController as? NSSplitViewController)
        let sidebar = try #require(split.splitViewItems.first?.viewController.view)
        let row = try #require(model.categories.firstIndex(of: .shortcuts))
        for query in ["", "scratch", ""] {
            model.query = query
            window.setContentSize(window.contentMinSize)
            split.view.layoutSubtreeIfNeeded()
            await Task.yield()
            guard query.isEmpty else { continue }
            let end = ContinuousClock.now + .seconds(2)
            let list = try #require(table(in: sidebar))
            while (list.selectedRow != row || !list.visibleRect.contains(list.rect(ofRow: row))) && ContinuousClock.now < end {
                await Task.yield()
                split.view.layoutSubtreeIfNeeded()
            }
            #expect(list.selectedRow == row)
            #expect(list.visibleRect.contains(list.rect(ofRow: row)))
            try captureQualityWindow(window, name: "settings-last-category", appearance: .aqua)
        }
    }

    @Test func shortcutSelectsAComparisonRowOutsideTheViewport() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = SettingsNavigation(defaults: defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(SettingsReviewView(model: model)))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = try #require(window.contentView)
        root.layoutSubtreeIfNeeded()
        let list = try #require(table(in: root))
        let rows = SettingsComparisonRows.actions(in: window)
        #expect(rows.count == list.numberOfRows)
        let last = try #require(rows.last)
        #expect(last.perform())
        // SwiftUI applies the selection and scroll in separate layout
        // passes. Wait for the real AppKit table rather than the binding.
        let end = ContinuousClock.now + .seconds(2)
        let index = list.numberOfRows - 1
        while (list.selectedRow != index || !list.visibleRect.intersects(list.rect(ofRow: index))) && ContinuousClock.now < end {
            await Task.yield()
            root.layoutSubtreeIfNeeded()
        }
        #expect(list.selectedRow == index)
        #expect(list.visibleRect.intersects(list.rect(ofRow: index)))
        let show = try #require(InterfaceShortcuts().controls(in: window).first { $0.target.title.contains("Show Setting") })
        #expect(show.perform())
        #expect(model.pendingReveal?.key == model.entries.last(where: { $0.isValue })?.key)
        #expect(!window.isVisible)
    }

    @Test func resetMenuChoosesOneChangedSettingAndUndoRestoresJustThatValue() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set("transport", forKey: "lastSettingsPane")
        defaults.set(7, forKey: "rewindSpeed")
        defaults.set(9, forKey: "fastForwardSpeed")
        let controller = SettingsWindowController(defaults: defaults)
        defer { controller.close() }
        let window = try #require(controller.window)
        let model = controller.navigation
        let bar = try #require(window.toolbar)
        let item = try #require(bar.items.compactMap { $0 as? NSMenuToolbarItem }.first)
        let menu = item.menu
        controller.settingsToolbar.menuNeedsUpdate(menu)
        let choices = try #require(menu.items.first?.submenu)
        let index = try #require(choices.items.firstIndex { $0.representedObject as? String == "rewindSpeed" })
        choices.performActionForItem(at: index)
        #expect(model.pendingReset.map(\.key) == ["rewindSpeed"])
        #expect(defaults.integer(forKey: "rewindSpeed") == 7)
        model.confirmReset()
        #expect(defaults.integer(forKey: "rewindSpeed") != 7)
        defaults.set(5, forKey: "fastForwardSpeed")
        controller.settingsToolbar.menuNeedsUpdate(menu)
        let undo = try #require(menu.items.firstIndex { $0.title == "Undo Reset" })
        #expect(menu.items[undo].isEnabled)
        menu.performActionForItem(at: undo)
        #expect(defaults.integer(forKey: "rewindSpeed") == 7)
        #expect(defaults.integer(forKey: "fastForwardSpeed") == 5)
        #expect(model.undoReset == nil)
    }
}

extension SettingsSidebarTests {
    @Test func sectionsReachEveryFormExactlyOnce() {
        #expect(SettingsPane.categories.map(\.title) == [
            "General", "Editing", "Playback", "Recording", "Audio", "Appearance",
            "Files", "Effects", "Accessibility", "Keyboard Shortcuts"
        ])
        let sections = SettingsPane.categories.flatMap(\.sections)
        #expect(sections.count == SettingsPane.allCases.count)
        #expect(Set(sections) == Set(SettingsPane.allCases))
    }

    @Test func projectOverrideActionInheritsOnlyItsOwnValueAndCanBeUndone() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let project = ProjectPreferences(application: defaults, suite: domain)
        defaults.set(true, forKey: "showOverview")
        let controller = SettingsWindowController(defaults: project.defaults, project: project)
        defer { controller.close() }
        let model = controller.navigation
        let window = try #require(controller.window)
        window.appearance = NSAppearance(named: .aqua)
        model.show(.display)
        project.defaults.set(false, forKey: "showOverview")
        project.defaults.set(false, forKey: "showMeter")
        await model.revealTask?.value
        window.contentView?.layoutSubtreeIfNeeded()
        let action = try #require(controller.navigationActions(scope: "Project Settings").first {
            $0.target.controlName == "inherit.showOverview"
        })
        try captureQualityWindow(window, name: "project-overrides", appearance: .aqua)
        try captureQualityWindow(window, name: "project-overrides-dark", appearance: .darkAqua)
        #expect(action.perform())
        #expect(!action.perform())
        #expect(project.defaults.bool(forKey: "showOverview"))
        #expect(!project.defaults.bool(forKey: "showMeter"))
        #expect(!project.overrides(key: "showOverview"))
        #expect(project.overrides(key: "showMeter"))
        model.restoreReset()
        #expect(!project.defaults.bool(forKey: "showOverview"))
        #expect(defaults.bool(forKey: "showOverview"))
    }
}

extension SettingsSidebarTests {
    @Test func composingASearchTermKeepsReturnAndArrowsWithTheInputMethod() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let controller = SettingsWindowController(defaults: defaults)
        defer { controller.close() }
        let toolbar = controller.settingsToolbar
        toolbar.speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
        let window = try #require(controller.window)
        window.contentView?.layoutSubtreeIfNeeded()
        let field = try #require(window.toolbar?.items.compactMap { $0.view as? NSSearchField }.first)
        try #require(toolbar.focusSearch())
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("take", replacementRange: editor.selectedRange())
        editor.setMarkedText("名", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        try #require(editor.hasMarkedText())
        for selector in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertNewline(_:))] {
            #expect(!toolbar.control(field, textView: editor, doCommandBy: selector))
        }
        #expect(controller.navigation.highlightedMatch == nil)
        #expect(window.firstResponder === editor)
        #expect(editor.string == "take名")
        editor.unmarkText()
    }

    @Test func toolbarArrowsBrowseMatchesBeforeReturnEditsOne() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let controller = SettingsWindowController(defaults: defaults)
        defer { controller.close() }
        let model = controller.navigation
        let window = try #require(controller.window)
        let toolbar = controller.settingsToolbar
        var spoken = [String]()
        toolbar.speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { true }, post: { text, _ in spoken.append(text) })
        window.setContentSize(window.contentMinSize)
        window.contentView?.layoutSubtreeIfNeeded()
        let field = try #require(window.toolbar?.items.compactMap { $0.view as? NSSearchField }.first)
        try #require(toolbar.focusSearch())
        let search = try #require(field.currentEditor() as? NSTextView)
        #expect(search.enabledTextCheckingTypes == 0)
        search.insertText("take name", replacementRange: search.selectedRange())
        try #require(model.results.prefix(2).map(\.key) == ["takeName", "takePattern"])
        for selector in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveDown(_:)),
                         #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:))] {
            #expect(toolbar.control(field, textView: search, doCommandBy: selector))
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        #expect(spoken.count == 4)
        #expect(spoken.last?.hasPrefix("Take name pattern") == true)
        #expect(model.highlightedMatch == "takePattern")
        #expect(window.firstResponder === search)
        #expect(model.pane == .editing)
        #expect(toolbar.control(field, textView: search, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        await model.revealTask?.value
        #expect(model.pane == .recording)
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor !== search)
        editor.insertText("{prefix}-{counter}", replacementRange: editor.selectedRange())
        #expect(defaults.string(forKey: "takePattern") == "{prefix}-{counter}")
        #expect(model.query == "take name")
        #expect(!window.isVisible)
    }

    @Test func exactSettingNameRanksAboveContainingLabelsAndClearsThePreviousHighlight() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = SettingsNavigation(defaults: defaults)
        model.highlightedMatch = "recordingInput"
        model.query = "Playback channels"
        #expect(model.highlightedMatch == nil)
        #expect(model.results.first?.key == "playbackPair")
        model.query = "Waveform"
        #expect(model.results.first?.key == "waveformColour")
        model.changedOnly = true
        #expect(model.results.isEmpty)
    }
}
