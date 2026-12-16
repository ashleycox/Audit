import AppKit

/// The test runner can drive AppKit for an entire suite within one outer
/// autorelease pool. Drain temporary window references after each dispatch
/// so closed offscreen windows and their document views can be released.
@MainActor private final class BackgroundTestApplication: NSApplication {
    override func sendEvent(_ event: NSEvent) {
        autoreleasepool { super.sendEvent(event) }
    }

    override func updateWindows() {
        autoreleasepool { super.updateWindows() }
    }
}

/// The host registers document classes for save and recovery tests. Do not
/// let AppKit open a real editor window just because a writable type exists.
@MainActor private final class BackgroundTestDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }
}

@main
enum AUditApplication {
    @MainActor static func main() {
        #if AUDIT_INTERACTIVE_TESTS
        // XCUIApplication relaunches the dedicated foreground host for each
        // scenario. Clear only this disposable domain, before any store or
        // window reads it. Launch arguments still select the startup action.
        let testDomain = "com.tbmw.AUdit.InteractiveTests"
        guard Bundle.main.bundleIdentifier == testDomain else { exit(EXIT_FAILURE) }
        UserDefaults.standard.removePersistentDomain(forName: testDomain)
        #endif
        // Choose the host before creating the shared AppKit application. Tests need the
        // event loop without activation, while a command-line invocation exits before
        // constructing the menu bar.
        if Bundle.main.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool == true {
            // The background test bundle only needs AppKit's event loop for XCTest.
            _ = AudioDocumentController()
            let app = BackgroundTestApplication.shared
            let delegate = BackgroundTestDelegate()
            app.setActivationPolicy(.prohibited)
            app.delegate = delegate
            withExtendedLifetime(delegate) { app.run() }
            return
        }
        if ProcessInfo.processInfo.environment["AUDIT_REQUIRE_BACKGROUND_HOST"] == "1" {
            FileHandle.standardError.write(Data("The AUdit background test plan requires the BackgroundTests build configuration.\n".utf8))
            exit(EXIT_FAILURE)
        }
        if let status = SoundBatchCommandLine.runIfRequested() { exit(status) }
        let documents = AudioDocumentController()
        let app = ShortcutApplication.shared
        let delegate = ApplicationDelegate(documents: documents)
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        documents.autosavingDelay = Double(min(3600, max(5, UserDefaults.standard.object(forKey: "recoveryDelay") as? Int ?? 60)))
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    private var menus: ApplicationMenus?
    private let launch: DocumentLaunch

    init(documents: AudioDocumentController) {
        launch = DocumentLaunch(documents: documents)
        super.init()
    }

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

    func application(_ application: NSApplication, willPresentError error: Error) -> Error {
        OperationIssue.forPresentation(error)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // AppKit distinguishes a normal launch from opening or printing
        // files, restoring windows, running a Service and other requests.
        let regular = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        if regular { NSApp.activate() }
        launch.finishLaunching(defaultLaunch: regular)
        RecordingMenuController.shared.startObserving()
        let retention = LocalRetention(.standard)
        if retention.active {
            Task {
                let open = NSDocumentController.shared.documents.compactMap(\.fileURL)
                let bookmark = UserDefaults.standard.data(forKey: "takesFolder")
                do { try await retention.maintain(open: open, bookmark: bookmark) }
                catch { NSLog("Storage review: %@", error.localizedDescription) }
            }
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { RecordingMenuController.shared.dockMenu() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        launch.allowReopen()
        return true
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { launch.shouldOpenUntitled }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        // We handle even a cancelled or failed request. A fallback from
        // AppKit here would create an unwanted second document.
        launch.openUntitled()
        return true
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
