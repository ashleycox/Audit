import AppKit

@MainActor
enum PluginDisplayText {
    // Resolve the key window on demand because the active vendor editor can change between command
    // validation and dispatch.
    static var canReadKeyWindow: Bool { AUPluginDisplayReader.canRead(NSApp.keyWindow) }

    @discardableResult
    static func readKeyWindow() -> Bool { AUPluginDisplayReader.read(NSApp.keyWindow) }
}
