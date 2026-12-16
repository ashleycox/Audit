import AppKit
import Testing
@testable import AUdit

@MainActor struct ProjectPreferencesTests {
    @Test func inheritOverrideSaveReopenAndReset() throws {
        let domain = UUID().uuidString
        let application = try #require(UserDefaults(suiteName: domain))
        defer { application.removePersistentDomain(forName: domain) }
        application.set(2, forKey: "rewindSpeed")
        let prefs = ProjectPreferences(application: application, suite: domain)
        let session = TimelineSession(preferences: prefs)
        session.load(TimelineProject())
        #expect(session.defaults.integer(forKey: "rewindSpeed") == 2)
        #expect(session.canPerform(.projectSettings))
        session.defaults.set(5, forKey: "rewindSpeed")
        session.defaults.set("test", forKey: "shortcutLibrary.v1")
        #expect(application.integer(forKey: "rewindSpeed") == 2)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".audit")
        defer { try? FileManager.default.removeItem(at: url) }
        try TimelineArchive.write(session.project, to: url)
        let next = ProjectPreferences(application: application, suite: domain)
        next.load(try TimelineArchive.read(from: url).preferences)
        #expect(next.defaults.integer(forKey: "rewindSpeed") == 5)
        #expect(next.defaults.string(forKey: "shortcutLibrary.v1") != "test")
        let navigation = SettingsNavigation(defaults: next.defaults, project: next)
        #expect(!navigation.panes.contains(.shortcuts))
        navigation.reset(SettingEntry.catalogue(in: next.defaults).filter { $0.pane == .transport })
        #expect(next.defaults.integer(forKey: "rewindSpeed") == 2)
        #expect(session.defaults.integer(forKey: "rewindSpeed") == 5)
    }

    @Test func window() throws {
        let prefs = ProjectPreferences()
        let controller = SettingsWindowController(defaults: prefs.defaults, project: prefs)
        let window = try #require(controller.window)
        defer { controller.close() }
        controller.navigation.show(.editing)
        try captureQualityWindow(window, name: "project-settings", appearance: .aqua)
        window.setContentSize(window.contentMinSize)
        try captureQualityWindow(window, name: "project-settings-small", appearance: .darkAqua)
    }
}
