import AppKit
import Testing
@testable import AUdit

@MainActor struct HelpBookTests {
    @Test func bundledContentsLinksToTheRecordingTopic() throws {
        let book = try helpBook()
        #expect(book.bundleIdentifier == "com.tbmw.audit.help")
        let accessPath = try #require(book.object(forInfoDictionaryKey: "HPDBookAccessPath") as? String)
        let english = try englishResources(in: book)
        let contents = try html(at: english.appending(path: accessPath))
        // Resolve the link from the bundled start page and open that path so missing or misnamed topics
        // cannot pass by appearing in the source manual alone.
        let topicLink = try #require(contents.nodes(forXPath: "//a[normalize-space(.) = 'Set up a multitrack recording']/@href").first?.stringValue)
        let topic = try html(at: english.appending(path: topicLink))
        #expect(try topic.nodes(forXPath: "//h1[normalize-space(.) = 'Set up a multitrack recording']").count == 1)
    }

    @Test func everyBundledTopicHasDescribedScreenshots() throws {
        let book = try helpBook()
        let english = try englishResources(in: book)
        let accessPath = try #require(book.object(forInfoDictionaryKey: "HPDBookAccessPath") as? String)
        let contents = try html(at: english.appending(path: accessPath))
        let links = try contents.nodes(forXPath: "//a[starts-with(@href, 'topics/')]/@href").compactMap(\.stringValue)
        try #require(!links.isEmpty)
        let imageDirectory = english.appending(path: "images", directoryHint: .isDirectory).standardizedFileURL

        for link in links {
            let topicURL = english.appending(path: link)
            let topic = try html(at: topicURL)
            let images = try topic.nodes(forXPath: "//img")
            #expect(!images.isEmpty, "\(link) needs a screenshot.")
            for image in images {
                let source = try #require(image.nodes(forXPath: "./@src").first?.stringValue)
                let fullSize = try #require(image.nodes(forXPath: "../@href").first?.stringValue)
                let alternative = try #require(image.nodes(forXPath: "./@alt").first?.stringValue)
                #expect(fullSize == source)
                #expect(!alternative.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        "\(source) in \(link) needs alternative text.")
                let file = try #require(URL(string: source, relativeTo: topicURL)).standardizedFileURL
                #expect(file.isFileURL)
                #expect(file.deletingLastPathComponent() == imageDirectory)
                #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)),
                        "\(source) in \(link) is missing from the bundle.")
            }
        }
    }

    /// Follow the bold menu paths in the shipped instructions through the
    /// visible menu tree. Use a fresh menu bar, including optional updates,
    /// so this check works without a document or a network connection.
    @Test func documentedMenuPathsMatchTheInstalledMenus() throws {
        let english = try englishResources(in: helpBook())
        let pages = try FileManager.default.contentsOfDirectory(
            at: english.appending(path: "topics"), includingPropertiesForKeys: nil
        )
        var paths = Set<String>()
        try withInstalledMenus(MenuUpdateStub()) { _, _, _ in
            func visit(_ menu: NSMenu, under prefix: [String]) {
                for item in menu.items where !item.isSeparatorItem && !item.isHidden && !item.isAlternate {
                    let components = prefix + [item.submenu?.title ?? item.title]
                    paths.insert(components.joined(separator: " → "))
                    if let child = item.submenu { visit(child, under: components) }
                }
            }
            visit(try #require(NSApp.mainMenu), under: [])
        }
        var checked = Set<String>()
        for page in pages where page.pathExtension == "html" {
            let topic = try html(at: page)
            for label in try topic.nodes(forXPath: "//strong").compactMap(\.stringValue) {
                let parts = label.components(separatedBy: " → ")
                guard parts.count > 1, paths.contains(parts[0]) else { continue }
                // Further steps inside Settings name controls, not submenus.
                // AppKit appends the last operation to Undo while editing.
                let path: String
                if label.hasPrefix("AUdit → Settings… → ") { path = "AUdit → Settings…" }
                else if label.hasPrefix("Edit → Undo ") { path = "Edit → Undo" }
                else { path = label }
                if checked.insert(path).inserted {
                    #expect(paths.contains(path), "Check \(page.lastPathComponent) for “\(label)”.")
                }
            }
        }
        // Also catch a change in Help markup that silently skips all links.
        #expect(checked.contains("File → Open…"))
        #expect(checked.contains("Edit → Selection → Set Selection…"))
    }

    @Test func shortcutReferenceTablesHaveAccessibleNamesAndScopedHeaders() throws {
        let english = try englishResources(in: helpBook())
        let topic = try html(at: english.appending(path: "topics/default-keyboard-shortcuts.html"))
        let tables = try topic.nodes(forXPath: "//table")
        try #require(!tables.isEmpty)
        let headings = try topic.nodes(forXPath: "//h2[normalize-space(.) != '']/@id").compactMap(\.stringValue)
        for table in tables {
            let label = try #require(table.nodes(forXPath: "./@aria-labelledby").first?.stringValue)
            #expect(headings.contains(label))
            #expect(try table.nodes(forXPath: "./thead/tr/th[@scope='col']").count == 2)
            let rows = try table.nodes(forXPath: "./tbody/tr")
            try #require(!rows.isEmpty)
            for row in rows {
                #expect(try row.nodes(forXPath: "./th[@scope='row'] | ./td").map(\.name) == ["th", "td"])
            }
        }
        #expect(try topic.nodes(forXPath: "//tbody/tr[th[normalize-space(.) = 'AUdit Help'] and td[normalize-space(.) = 'F1']]").count == 1)
    }

    @Test func shortcutReferenceMatchesTheFactoryLayout() throws {
        let english = try englishResources(in: helpBook())
        let topic = try html(at: english.appending(path: "topics/default-keyboard-shortcuts.html"))
        let factory = ShortcutPreset.factory.bindings
        var documented = Set<String>()

        // Compare the shipped tables with the app's catalogue. The same label can mean
        // different things in the editor and the review window, particularly Stop.
        for table in try topic.nodes(forXPath: "//table") {
            let section = try #require(table.nodes(forXPath: "./@aria-labelledby").first?.stringValue)
            for row in try table.nodes(forXPath: "./tbody/tr") {
                let action = try #require(row.nodes(forXPath: "th").first?.stringValue)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let keys = try #require(row.nodes(forXPath: "td").first?.stringValue)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard keys != "unassigned" else { continue }
                let id: String?
                if section == "review-staged-edits-and-repair-centre" {
                    let title = "\(StagedEditsView.scope) › \(action) — Activate"
                    id = StagedEditsView.shortcutTargets.first { $0.title == title }?.id
                } else if section == "keys-in-audio-clipboards" || section == "keys-in-takes-and-comping" {
                    let scope = section == "keys-in-audio-clipboards" ? EditingSheetShortcuts.clipboards : EditingSheetShortcuts.takes
                    let title = "\(scope) › \(action) — Activate"
                    id = EditingSheetShortcuts.targets.first { $0.title == title }?.id
                } else {
                    id = EditorCommand.allCases.first { $0.title == action }?.rawValue
                        ?? NativeMenuShortcut(rawValue: action)?.target.id
                }
                let identifier = try #require(id, "Unknown action in \(section): \(action)")
                let bindings = try #require(factory[identifier], "\(action) has no factory shortcut.")
                let inserted = documented.insert(identifier).inserted
                #expect(inserted, "Duplicate entry for \(action) in \(section).")
                let printed = keys.components(separatedBy: " or ").map { shortcutWords($0) }
                let expected = bindings.map { shortcutWords($0.spokenLabel) }
                #expect(printed.sorted() == expected.sorted(), "\(section) — \(action)")
            }
        }
        // Check the reverse direction too, including commands described as unassigned.
        #expect(documented == Set(factory.keys))
    }

    // The printed guide spells out punctuation and omits “Arrow”. Allow either order
    // for simultaneous modifiers, but keep the order of a held key and its trigger.
    private func shortcutWords(_ value: String) -> String {
        // Match whole key names so “Comma” never changes the modifier “Command”.
        let punctuation = ["Comma": ",", "Backslash": "\\"]
        let parts = value.replacingOccurrences(of: "Press and release ", with: "")
            .split { $0 == "+" || $0 == " " }
            .filter { $0 != "Arrow" }
            .map { punctuation[String($0)] ?? String($0) }
        let modifiers = parts.prefix { ["Command", "Control", "Option", "Shift"].contains($0) }
        return (modifiers.sorted() + parts.dropFirst(modifiers.count)).joined(separator: " ")
    }

    @Test func effectPresetIndexMatchesTheFactoryMenus() throws {
        let english = try englishResources(in: helpBook())
        let topic = try html(at: english.appending(path: "topics/factory-effect-preset-index.html"))
        // Include both the bundled parameter library and the presets supplied in Swift.
        // Personal presets must never change the expected contents of the manual.
        var entries: [String: [String]] = [:]
        for paragraph in try topic.nodes(forXPath: "//p[strong]") {
            let text = try #require(paragraph.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = text.components(separatedBy: " — ")
            guard parts.count == 2 else { continue }
            let effect = parts[0]
            try #require(parts[1].hasSuffix("."), "Incomplete preset list for \(effect).")
            #expect(entries[effect] == nil, "Duplicate preset list for \(effect).")
            entries[effect] = String(parts[1].dropLast()).components(separatedBy: " · ").sorted()
        }
        for effect in EffectDefinition.all {
            let names = EffectPresetStore.factory(for: effect).keys.sorted()
            guard !names.isEmpty else { continue }
            let listed = entries.removeValue(forKey: effect.title)
            #expect(listed == names, "\(effect.title)")
        }
        #expect(entries.isEmpty, "Unknown effects in the index: \(entries.keys.sorted())")
    }

    @Test func systemHelpMenuAndF1UseTheSameCommandWithoutADocument() throws {
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        let menus = ApplicationMenus(shortcuts: store, keyWindow: { nil })
        menus.install()

        let menu = try #require(NSApp.mainMenu?.item(withTitle: "Help")?.submenu)
        #expect(NSApp.helpMenu === menu)
        let item = try #require(menu.item(withTitle: "AUdit Help"))
        #expect(menus.validateMenuItem(item))
        let commandID = try #require(item.representedObject as? String)
        #expect(commandID == EditorCommand.openHelp.rawValue)
        let key = ShortcutChord("f1").menuKey
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 122))
        var routed: EditorCommand?
        #expect(InterfaceShortcuts().handle(event, store: store, keyWindow: nil) { routed = $0; return true })
        #expect(routed?.rawValue == commandID)
    }

    @Test func donateMenuAndAssignedShortcutOpenTheSameURLWithoutADocument() throws {
        let original = (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus)
        defer { (NSApp.mainMenu, NSApp.windowsMenu, NSApp.helpMenu, NSApp.servicesMenu, ApplicationActions.auxiliaryMenus) = original }
        let domain = "DonateShortcut." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = ShortcutStore(defaults: defaults)
        var opened: [URL] = []
        // Exercise both dispatch routes without opening the user's browser.
        let menus = ApplicationMenus(shortcuts: store, openExternalURL: { opened.append($0); return true }, keyWindow: { nil })
        menus.install()

        let menu = try #require(NSApp.helpMenu)
        let item = try #require(menu.item(withTitle: "Donate to AUdit"))
        let action = try #require(item.action)
        #expect(menus.validateMenuItem(item))
        #expect(store.shortcuts(for: .donate).isEmpty)
        #expect(NSApp.sendAction(action, to: item.target, from: item))

        let chord = ShortcutChord("f17")
        try store.assign(chord, to: .donate)
        let code = try #require(ShortcutChord.specialKeys.first { $0.name == chord.key }?.code)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags, timestamp: 0,
            windowNumber: 0, context: nil, characters: chord.menuKey, charactersIgnoringModifiers: chord.menuKey, isARepeat: false, keyCode: code))
        #expect(InterfaceShortcuts().handle(event, store: store, keyWindow: nil))
        let destination = "https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE"
        #expect(opened.map(\.absoluteString) == [destination, destination])
    }

    private func helpBook() throws -> Bundle {
        let resources = try #require(Bundle.main.resourceURL)
        return try #require(Bundle(url: resources.appending(path: "AUdit.help")))
    }

    private func englishResources(in book: Bundle) throws -> URL {
        try #require(book.resourceURL).appending(path: "en.lproj")
    }

    private func html(at url: URL) throws -> XMLDocument {
        try XMLDocument(contentsOf: url, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
    }
}
