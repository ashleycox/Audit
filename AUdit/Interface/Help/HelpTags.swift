import AppKit
import SwiftUI

@MainActor
final class HelpTags: NSObject, NSViewToolTipOwner {
    static let shared = HelpTags()
    static let preference = "showHelpTags"

    @MainActor private final class Registration {
        weak var view: NSView?
        let bounds: NSRect
        let tag: NSView.ToolTipTag

        init(view: NSView, tag: NSView.ToolTipTag) {
            self.view = view
            self.bounds = view.bounds
            self.tag = tag
        }
    }

    private var registrations: [ObjectIdentifier: Registration] = [:]
    private var preferencesObserver: NSObjectProtocol?
    private var lastPreference = HelpTags.enabled()
    static func enabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: preference) as? Bool ?? true
    }

    func install() {
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResizeNotification] {
            center.addObserver(self, selector: #selector(updateWindow(_:)), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(removeWindow(_:)), name: NSWindow.willCloseNotification, object: nil)
        preferencesObserver = center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.preferenceChanged() }
        }
    }

    @objc private func updateWindow(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        update(window)
    }

    @objc private func removeWindow(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        remove(ObjectIdentifier(window))
    }

    private func preferenceChanged() {
        let enabled = Self.enabled()
        guard enabled != lastPreference else { return }
        lastPreference = enabled
        if let menu = NSApp.mainMenu { Self.apply(to: menu) }
        for window in NSApp.windows where window.isVisible {
            update(window)
            window.toolbar?.validateVisibleItems()
        }
    }

    private func remove(_ key: ObjectIdentifier) {
        if let registration = registrations.removeValue(forKey: key) { registration.view?.removeToolTip(registration.tag) }
    }

    private func update(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        guard Self.enabled(), let view = window.contentView, !view.bounds.isEmpty else { remove(key); return }
        if let registration = registrations[key], registration.view === view, registration.bounds == view.bounds { return }
        remove(key)
        let tag = view.addToolTip(view.bounds, owner: self, userData: nil)
        registrations[key] = Registration(view: view, tag: tag)
    }

    // Resolve help at the current pointer location using AppKit's accessibility hit test. Hosted
    // controls can move as the view is laid out.
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        guard Self.enabled(), let window = view.window else { return "" }
        let screenPoint = window.convertPoint(toScreen: view.convert(point, to: nil))
        guard let element = AUditHelpHitTest(view, screenPoint) else { return "" }
        return Self.text(for: element as AnyObject)
    }

    static func text(for element: AnyObject) -> String {
        let help = AUditControlString(element, NSAccessibility.Attribute.help.rawValue)
        if !help.isEmpty { return help }
        let role = AUditControlString(element, NSAccessibility.Attribute.role.rawValue)
        let attributes: [NSAccessibility.Attribute] = role == NSAccessibility.Role.staticText.rawValue
            ? [.title, .description, .value] : [.title, .description, .placeholderValue]
        let label = attributes.lazy.map {
            $0 == .title ? AUditControlTitle(element) : AUditControlString(element, $0.rawValue)
        }.first { !$0.isEmpty }
        guard let label, !label.isEmpty else { return "" }
        switch role {
        case NSAccessibility.Role.button.rawValue:
            // If AppKit asks for the window's fallback tooltip instead
            // of SwiftUI's own, keep the reading on compact buttons too.
            let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
            if let button = element as? NSObject, button.responds(to: selector),
               let value = button.perform(selector)?.takeUnretainedValue() as? String,
               !value.isEmpty, value != label {
                return String("\(label) · \(value)".prefix(200))
            }
            return String(label.prefix(200))
        case NSAccessibility.Role.checkBox.rawValue, "AXSwitch": return "Turn \(label) on or off."
        case NSAccessibility.Role.slider.rawValue, NSAccessibility.Role.incrementor.rawValue: return "Adjust \(label)."
        case NSAccessibility.Role.popUpButton.rawValue, NSAccessibility.Role.menuButton.rawValue: return "Choose an option for \(label)."
        case NSAccessibility.Role.textField.rawValue, NSAccessibility.Role.textArea.rawValue: return "Enter \(label)."
        case NSAccessibility.Role.window.rawValue, NSAccessibility.Role.application.rawValue: return ""
        default: return String(label.prefix(200))
        }
    }

    // Propagate the preference recursively so nested and visible menu items apply the same
    // policy.
    static func apply(to menu: NSMenu, defaults: UserDefaults = .standard, timeline: TimelineSession? = nil) {
        let enabled = enabled(in: defaults)
        for item in menu.items where !item.isSeparatorItem {
            let contextCommand = EditorCommand.contextMenuCommand(for: item)
            if let contextCommand { item.setAccessibilityIdentifier(contextCommand.contextMenuIdentifier) }
            let command = (item.representedObject as? String).flatMap(EditorCommand.init(rawValue:)) ?? contextCommand
            let hint = command.flatMap { timeline?.recordingHelp(for: $0) ?? $0.helpTagText }
            item.toolTip = enabled ? hint ?? item.title : nil
            if let hint { item.setAccessibilityHelp(enabled && hint != item.title ? hint : nil) }
            if let submenu = item.submenu { apply(to: submenu, defaults: defaults, timeline: timeline) }
        }
    }
}

extension View {
    /// Supplies native hover help and an accessibility hint when help tags are enabled.
    func helpTag(_ explanation: String) -> some View {
        modifier(HelpTagModifier(explanation: explanation))
    }

    /// Icon buttons and compact readings need their full label or value
    /// on hover. VoiceOver already speaks that information when focused.
    func hoverHelpTag(_ reading: String) -> some View {
        helpTag(reading).accessibilityHint("")
    }
}

private struct HelpTagModifier: ViewModifier {
    let explanation: String
    @AppStorage(HelpTags.preference) private var enabled = true

    func body(content: Content) -> some View {
        content.help(enabled ? explanation : "")
    }
}
