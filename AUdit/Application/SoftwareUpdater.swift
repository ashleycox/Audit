import Foundation

#if AUDIT_DIRECT_UPDATES
import Security
import Sparkle
#endif

/// The menus use the same updater for validation and dispatch. Background tests can exercise
/// those paths with an in-memory updater and without starting Sparkle or connecting to a feed.
@MainActor
protocol UpdateControlling: AnyObject {
    var canCheckForUpdates: Bool { get }
    var automaticallyChecksForUpdates: Bool { get set }
    func checkForUpdates()
}

@MainActor
enum SoftwareUpdater {
    static func start() -> (any UpdateControlling)? {
        #if AUDIT_DIRECT_UPDATES
        let bundle = Bundle.main
        guard let address = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let feedURL = URL(string: address), feedURL.scheme == "https", feedURL.host != nil,
              let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return nil }

        // Leave source builds alone by default. An opted-in developer build can use its own
        // feed and key. Copies exported with Developer ID can check without the local override.
        let developmentOverride = bundle.object(forInfoDictionaryKey: "AUditEnableDevelopmentUpdates") as? String == "YES"
        guard developmentOverride || hasDeveloperIDSignature() else { return nil }
        return SparkleUpdater()
        #else
        return nil
        #endif
    }

    #if AUDIT_DIRECT_UPDATES
    private static func hasDeveloperIDSignature() -> Bool {
        // Check the running process so an ad hoc or Apple Development build cannot replace
        // itself with a download just because it shares the distributed app's bundle ID.
        let signature = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        var requirement: SecRequirement?
        var code: SecCode?
        return SecRequirementCreateWithString(signature as CFString, [], &requirement) == errSecSuccess
            && SecCodeCopySelf([], &code) == errSecSuccess
            && code.map { SecCodeCheckValidity($0, [], requirement) == errSecSuccess } == true
    }
    #endif
}

#if AUDIT_DIRECT_UPDATES
@MainActor
private final class SparkleUpdater: UpdateControlling {
    // The standard driver presents update offers and asks before installing. Its Quit event
    // goes through ShortcutApplication.terminate so recordings and document saves are reviewed.
    private let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var canCheckForUpdates: Bool { controller.updater.canCheckForUpdates }

    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    func checkForUpdates() {
        guard canCheckForUpdates else { return }
        controller.checkForUpdates(nil)
    }
}
#endif
