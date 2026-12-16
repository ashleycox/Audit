import AppKit
import Testing
@testable import AUdit

/// Exercise the live form, including its native controls and scroll view.
/// Use a separate domain for each case and never order the window on screen.
@MainActor struct SettingsDisclosureTests {
    @Test(arguments: SettingsPane.allCases)
    func paneFitsAndHasAKeyboardRoute(_ pane: SettingsPane) async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(pane.rawValue, forKey: "lastSettingsPane")
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        let root = try #require(window.contentView)
        let router = InterfaceShortcuts()
        for (size, appearance, variant) in [(window.contentMinSize, NSAppearance.Name.aqua, "small"),
                                           (NSSize(width: 940, height: 700), .darkAqua, "large")] {
            window.setContentSize(size)
            window.appearance = NSAppearance(named: appearance)
            root.layoutSubtreeIfNeeded()
            await Task.yield()
            root.layoutSubtreeIfNeeded()
            let actions = router.controls(in: window)
            #expect(actions.contains { $0.target == ShortcutTarget(
                kind: "control", context: "AUdit Settings", name: "settings.search", action: "Focus") && $0.enabled })
            #expect(!window.isVisible)
            try captureQualityWindow(window, name: "pane-" + pane.rawValue + "-" + variant, appearance: appearance)
            // Capture illustrations before switching appearances. A
            // detached window updates its toolbar tint on the next pass.
            if variant == "small", [.editing, .files, .shortcuts, .generators, .recording, .analysis].contains(pane) {
                window.setContentSize(.init(width: 940, height: 700))
                root.layoutSubtreeIfNeeded()
                await Task.yield()
                let name = pane == .recording ? "settings-inputs" : "settings-" + pane.rawValue
                try captureQualityWindow(window, name: name, appearance: .aqua)
            }
        }
    }
}

extension SettingsDisclosureTests {
    /// Use the same AXPress delivered by a keyboard binding. A header in a
    /// scrolled-off row still has to work without showing a window.
    @Test(arguments: SettingsPane.allCases.filter { $0 != .generators })
    func groupButtonsRevealTheirOwnControls(_ pane: SettingsPane) async throws {
        let groups = SettingsGroup.allCases.filter { $0.pane == pane }
        guard !groups.isEmpty else { return }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(pane.rawValue, forKey: "lastSettingsPane")
        let controller = SettingsWindowController(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        let model = controller.navigation
        let root = try #require(window.contentView)
        window.setContentSize(window.contentMinSize)
        root.layoutSubtreeIfNeeded()
        await Task.yield()
        let router = InterfaceShortcuts()
        func visible() -> [InterfaceShortcuts.Action] {
            root.layoutSubtreeIfNeeded()
            return router.visibleControls(in: window)
        }
        var seen = Set(visible().map(\.target))
        for group in groups {
            let header = try #require(visible().first { $0.target.controlName == group.shortcutID }, "\(group)")
            #expect(header.enabled)
            #expect(SettingsReviewShortcuts.targets.union(RecordingShortcutCatalogue.targets).contains(header.target))
            #expect(!model.expandedGroups.contains(group))
            _ = header.perform()
            await model.revealTask?.value
            #expect(model.expandedGroups.contains(group))
            if group == groups.last {
                let form = try #require(model.paneScrollView?.documentView)
                let bounds = try #require(model.headerBounds(of: group, in: form))
                #expect(form.visibleRect.contains(bounds), "\(group)")
                let below = form.isFlipped ? form.visibleRect.maxY - bounds.maxY : bounds.minY - form.visibleRect.minY
                #expect(below >= 32, "\(group) needs room for the first row")
            }
            let children = Set(visible().map(\.target)).subtracting(seen)
            // With no saved setups the export library contains only a
            // description of where to create the first one.
            if group != .exportSetups { #expect(!children.isEmpty, "\(group) has no accessible controls") }
            seen.formUnion(children)
            // Account for transient actions such as the scroll bar and
            // its arrows. Verify every indexed Activate action in this group.
            for child in children where child.controlAction == "Activate" {
                guard let id = child.controlName, SettingsGroup.containing(id) == group else { continue }
                #expect(group.shortcutTargets.contains(child), "\(id) is missing from \(group)")
            }
        }
    }
}

extension SettingsDisclosureTests {
    @Test func searchingAnOptionTwiceReopensItsGroupAndPreservesOtherWindows() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = SettingsWindowController(defaults: defaults)
        let model = controller.navigation
        let other = SettingsNavigation(defaults: defaults)
        let window = try #require(controller.window)
        defer { window.close() }
        let entry = try #require(SettingEntry.catalogue(in: defaults).first { $0.key == "takeName" })
        window.setContentSize(window.contentMinSize)
        model.query = "take name prefix"
        let router = InterfaceShortcuts()
        for _ in 0..<2 {
            window.contentView?.layoutSubtreeIfNeeded()
            let result = try #require(router.visibleControls(in: window).first { $0.target.controlName == "search.takeName" })
            _ = result.perform()
            await model.revealTask?.value
            #expect(model.pane == .recording)
            #expect(model.expandedGroups == [.takeFiles])
            #expect(other.expandedGroups.isEmpty)
            #expect(!model.changed(entry))
            let field = try #require(window.firstResponder as? NSTextView)
            #expect(field.string == "Take")
            #expect(!field.visibleRect.isEmpty)
            model.expand(.takeFiles, false)
            await Task.yield()
        }
        #expect(model.expandedGroups.isEmpty)
    }

    @Test func projectCustomisationIsMarkedUntilResetAndSurvivesReopening() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let project = ProjectPreferences(application: defaults, suite: suite)
        let controller = SettingsWindowController(defaults: project.defaults, project: project)
        let window = try #require(controller.window)
        defer { window.close() }
        let model = controller.navigation
        window.appearance = NSAppearance(named: .aqua)
        let items = SettingEntry.catalogue(in: project.defaults)
        let key = "newTrack.linked"
        let entry = try #require(items.first { $0.key == key })
        var saved: Data?
        project.changed = { saved = $0 }
        model.show(.templates, setting: entry)
        await model.revealTask?.value
        #expect(!model.modifiedGroups(in: items).contains(.newTracks))
        let toggle = try #require(InterfaceShortcuts().visibleControls(in: window).first {
            $0.target.controlName == key && $0.target.controlAction == "Activate"
        })
        _ = toggle.perform()
        model.expand(.newTracks, false)
        #expect(model.modifiedGroups(in: items).contains(.newTracks))
        let copy = ProjectPreferences(application: defaults, suite: suite)
        let archive = try #require(saved)
        copy.load(archive)
        #expect(copy.defaults.bool(forKey: key))
        #expect(!defaults.bool(forKey: key))
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "settings-project-override", appearance: .aqua)
        try captureQualityWindow(window, name: "settings-project-override-dark", appearance: .darkAqua)
        model.reset([entry])
        #expect(!model.modifiedGroups(in: items).contains(.newTracks))
        model.undoReset?()
        #expect(model.modifiedGroups(in: items).contains(.newTracks))
    }
}

extension SettingsDisclosureTests {
    /// Frame the illustration at the relevant section, using the actual
    /// settings window. Leave the application and its last-open pane alone.
    @Test func expandedSettingsIllustrations() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let examples: [(String, [SettingsGroup], CGFloat)] = [
            ("settings-warning-inputs", [.transportRecord, .inputWarnings], 720),
            ("settings-recording", [.quickRecording], 535), ("settings-takes", [.takeFiles], 487),
            ("settings-display", [.channels], 620), ("settings-templates", [.newTracks], 690),
            ("pointer-settings", [.snap, .pointer], 790), ("fade-settings", [.fades, .afterEdit], 870),
            ("settings-sample", [.repair], 555), ("scrub-settings", [.scrub], 470),
            ("context-settings", [.auditions], 760), ("ruler-settings", [.rulers, .spectrum], 825),
            ("saved-layouts", [.windowLayout, .savedLayouts], 570),
            ("announcement-settings", [.announcements, .spokenPosition], 860),
            ("find-settings", [.find], 570), ("analysis-recipes", [.recipeChecks], 528),
            ("caption-delivery-settings", [.delivery], 630), ("settings-timing", [.timing], 555),
            ("settings-interchange", [.interchange], 510), ("settings-effects", [.comparison], 630),
            ("settings-storage", [.localStorage], 448), ("settings-regions", [.playRegions], 570)
        ]
        for (name, groups, height) in examples {
            let suite = UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let first = try #require(groups.first)
            defaults.set(first.pane.rawValue, forKey: "lastSettingsPane")
            if first == .takeFiles { defaults.set("{prefix}-{track}-{counter}", forKey: "takePattern") }
            let controller = SettingsWindowController(defaults: defaults)
            let model = controller.navigation
            let window = try #require(controller.window)
            defer { window.close() }
            window.appearance = NSAppearance(named: .aqua)
            window.setContentSize(NSSize(width: 806, height: height))
            for group in groups { model.expand(group, true) }
            let root = try #require(window.contentView)
            root.layoutSubtreeIfNeeded()
            await Task.yield()
            root.layoutSubtreeIfNeeded()
            let content = try #require(model.paneScrollView?.documentView)
            let rect = try #require(model.headerBounds(of: first, in: content))
            let y = content.isFlipped ? rect.minY : content.bounds.maxY - rect.maxY
            model.offsets[model.pane] = max(0, y - 22)
            model.restorePosition()
            try captureQualityWindow(window, name: "illustration-" + name, appearance: .aqua)
        }
    }
}
