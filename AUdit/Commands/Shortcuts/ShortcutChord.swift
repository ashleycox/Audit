import AppKit
import Carbon.HIToolbox

struct ShortcutModifiers: OptionSet, Hashable, Codable, Sendable {
    let rawValue: UInt8
    static let command = Self(rawValue: 1)
    static let shift = Self(rawValue: 2)
    static let option = Self(rawValue: 4)
    static let control = Self(rawValue: 8)

    var flags: NSEvent.ModifierFlags {
        var result = NSEvent.ModifierFlags()
        if contains(.command) { result.insert(.command) }
        if contains(.shift) { result.insert(.shift) }
        if contains(.option) { result.insert(.option) }
        if contains(.control) { result.insert(.control) }
        return result
    }

    init(rawValue: UInt8) { self.rawValue = rawValue }

    init(_ flags: NSEvent.ModifierFlags) {
        var modifiers = Self()
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        self = modifiers
    }

    var carbonFlags: Int {
        (contains(.command) ? cmdKey : 0) | (contains(.shift) ? shiftKey : 0)
            | (contains(.option) ? optionKey : 0) | (contains(.control) ? controlKey : 0)
    }
}

struct ShortcutChord: Hashable, Codable, Sendable {
    let key: String
    let modifiers: ShortcutModifiers
    let heldKey: String?

    init(_ key: String, _ modifiers: ShortcutModifiers = [], heldKey: String? = nil) {
        self.key = key.lowercased()
        self.modifiers = modifiers
        self.heldKey = heldKey?.lowercased()
    }

    // Index the press by key and modifiers. A held prefix is checked separately before
    // dispatch.
    var trigger: Self { Self(key, modifiers) }

    static let specialKeys: [(code: UInt16, name: String, symbol: String, scalar: UInt32)] = [
        (48, "tab", "Tab", 9), (36, "return", "Return", 13), (76, "enter", "Keypad Enter", 3), (53, "escape", "Escape", 27),
        (114, "insert", "Insert", 0xF727), (49, "space", "Space", 32), (51, "backspace", "⌫", 8), (117, "delete", "⌦", 0xF728),
        (123, "left", "←", 0xF702), (124, "right", "→", 0xF703),
        (125, "down", "↓", 0xF701), (126, "up", "↑", 0xF700),
        (115, "home", "Home", 0xF729), (119, "end", "End", 0xF72B),
        (116, "pageup", "Page Up", 0xF72C), (121, "pagedown", "Page Down", 0xF72D)
    ] + [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
        .enumerated().map { (UInt16($0.element), "f\($0.offset + 1)", "F\($0.offset + 1)", UInt32(0xF704 + $0.offset)) }

    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        let modifiers = ShortcutModifiers(event.modifierFlags)
        if let special = Self.specialKeys.first(where: { $0.code == event.keyCode }) {
            self.init(special.name, modifiers)
            return
        }
        guard !event.modifierFlags.contains(.function), let base = event.characters(byApplyingModifiers: []), base.count == 1,
              !base.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        self.init(base, modifiers)
    }

    private static let symbolCharacters = CharacterSet.punctuationCharacters.union(.symbols)

    var isUnmodifiedSymbol: Bool {
        heldKey == nil && modifiers.isEmpty && key.count == 1 && key.unicodeScalars.allSatisfy(Self.symbolCharacters.contains)
    }

    // Option and Shift can produce punctuation different from the base key. Offer that glyph
    // as a separate binding candidate.
    /// A layout can require Shift or Option to type a symbol that has a plain-key binding.
    static func producedGlyph(in event: NSEvent) -> Self? {
        guard event.type == .keyDown, !event.modifierFlags.contains(.function), let glyph = event.characters else { return nil }
        let mods = ShortcutModifiers(event.modifierFlags)
        guard !mods.isEmpty, mods.intersection([.command, .control]).isEmpty else { return nil }
        let chord = Self(glyph)
        return chord.isUnmodifiedSymbol ? chord : nil
    }

    var modifierFlags: NSEvent.ModifierFlags { modifiers.flags }

    var isFunctionKey: Bool { key.first == "f" && Self.specialKeys.contains { $0.name == key } }

    /// Cocoa text fields retain typing, navigation, standard editing and Control-key editing commands.
    var availableDuringTextEntry: Bool {
        guard heldKey == nil else { return false }
        if isFunctionKey { return true }
        guard !modifiers.intersection([.command, .control]).isEmpty, modifiers != .control else { return false }
        return !modifiers.contains(.command) || !["a", "c", "x", "v", "z", "left", "right", "up", "down", "backspace", "delete"].contains(key)
    }

    var menuKey: String {
        guard heldKey == nil else { return "" }
        if let special = Self.specialKeys.first(where: { $0.name == key }), let scalar = UnicodeScalar(special.scalar) {
            return String(scalar)
        }
        return key
    }

    private var modifierSymbols: String {
        [(ShortcutModifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
            .filter { modifiers.contains($0.0) }.map(\.1).joined()
    }

    var label: String {
        let triggerLabel = modifierSymbols + (Self.specialKeys.first { $0.name == key }?.symbol ?? key.uppercased())
        return heldKey.map { "\(Self($0).label) + \(triggerLabel)" } ?? triggerLabel
    }

    private var keyName: String {
        switch key {
        case "backspace": "Backspace"
        case "delete": "Forward Delete"
        case "left", "right", "up", "down": key.capitalized + " Arrow"
        default: Self.specialKeys.first { $0.name == key }?.symbol ?? key.uppercased()
        }
    }

    var displayLabel: String {
        let triggerLabel = modifierSymbols + keyName
        return heldKey.map { "\(Self($0).keyName) + \(triggerLabel)" } ?? triggerLabel
    }

    var spokenLabel: String {
        let flags = [(ShortcutModifiers.control, "Control"), (.option, "Option"), (.shift, "Shift"), (.command, "Command")]
        let triggerLabel = (flags.compactMap { modifiers.contains($0.0) ? $0.1 : nil } + [keyName]).joined(separator: " ")
        return heldKey.map { "Hold \(Self($0).keyName) and press \(triggerLabel)" } ?? triggerLabel
    }

    var isValid: Bool {
        guard modifiers.rawValue < 16 else { return false }
        if let heldKey, heldKey == key || heldKey != heldKey.lowercased() || !Self(heldKey).isValid { return false }
        if Self.specialKeys.contains(where: { $0.name == key }) { return true }
        return key.count == 1 && key == key.lowercased() &&
            key.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.whitespacesAndNewlines.contains($0) }
    }
}
