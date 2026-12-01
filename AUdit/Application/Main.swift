import AppKit

@main
enum AUditApplication {
    @MainActor static func main() {
        // Choose the host before creating the shared AppKit application. Tests need the
        // event loop without activation, while a command-line invocation exits before
        // constructing the menu bar.
        if Bundle.main.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool == true {
            // The background test bundle only needs AppKit's event loop for XCTest.
            _ = AudioDocumentController()
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            app.run()
            return
        }
        if ProcessInfo.processInfo.environment["AUDIT_REQUIRE_BACKGROUND_HOST"] == "1" {
            FileHandle.standardError.write(Data("The AUdit background test plan requires the BackgroundTests build configuration.\n".utf8))
            exit(EXIT_FAILURE)
        }
        if let status = SoundBatchCommandLine.runIfRequested() { exit(status) }
        let documents = AudioDocumentController()
        let app = ShortcutApplication.shared
        let delegate = ApplicationDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        documents.autosavingDelay = Double(min(3600, max(5, UserDefaults.standard.object(forKey: "recoveryDelay") as? Int ?? 60)))
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    private var menus: ApplicationMenus?

    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["closeGapAfterDelete": true, "rewindSpeed": 3.0,
                                                 "fastForwardSpeed": 3.0, "announceMarkers": true,
                                                 "announceDeletes": true, "announceSeekPaused": true])
        // Create one updater for the app menu and shortcut dispatch. The batch tool and
        // background test host return before this delegate is constructed.
        menus = ApplicationMenus(softwareUpdater: SoftwareUpdater.start())
        menus?.install()
        HelpTags.shared.install()
        InterfaceShortcuts.shared.install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        RecordingMenuController.shared.startObserving()
        let retention = UserDefaults.standard.integer(forKey: "archivedTakeRetention")
        if retention > 0 {
            Task {
                do { try await TakeRecovery.maintain(days: retention) }
                catch { NSLog("Take backup review: %@", error.localizedDescription) }
            }
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { RecordingMenuController.shared.dockMenu() }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { UserDefaults.standard.string(forKey: "launchAction") != "none" }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        guard NSDocumentController.shared.documents.isEmpty else { return true }
        switch UserDefaults.standard.string(forKey: "launchAction") {
        case "none": return true
        case "project": return ApplicationActions.run(.newProject)
        case "open": return ApplicationActions.run(.openDocument)
        default: return ApplicationActions.run(.newSound)
        }
    }
}


@MainActor
@objc(AUditShortcutApplication) final class ShortcutApplication: NSApplication {
    private let recordingQuitReview = RecordingQuitReview()

    override func terminate(_ sender: Any?) {
        recordingQuitReview.request(documents: { NSDocumentController.shared.documents }, standalone: {
            RecordingMenuController.shared.finishForQuit()
        }) {
            super.terminate(sender)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        // The router can consume either phase of a held binding. Pass unhandled events to
        // AppKit so the responder chain still receives text input and native shortcuts.
        if event.type == .keyDown || event.type == .keyUp, InterfaceShortcuts.shared.handle(event) { return }
        super.sendEvent(event)
    }
}
