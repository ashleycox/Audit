import AppKit
import SwiftUI

/// Resolve bindings without invoking them. All state belongs to one router so
/// tests can supply a silent sink and never install a system event monitor.
@MainActor final class ShortcutExplorer {
    private var announce: ((String) -> Void)?
    private var panel: NSPanel?
    private var prefix: (key: String, code: UInt16)?
    private var consumed = Set<UInt16>()
    var active: Bool { announce != nil }

    func begin(announce: @escaping (String) -> Void) {
        self.announce = announce
        announce("Shortcut Help on. Press keys to hear their actions. Escape exits.")
    }

    func show(in window: NSWindow?, speech: EditorSpeech) {
        if active { finish(); return }
        let panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 460, height: 104),
                            styleMask: [.nonactivatingPanel, .titled, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "Shortcut Help"
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        let screen = window?.screen ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - 18))
        }
        self.panel = panel
        begin { [weak panel] description in
            speech.speak(description)
            guard let panel else { return }
            let view = NSHostingView(rootView: ShortcutHelpMessage(message: description))
            panel.contentView = view
            panel.setContentSize(view.fittingSize)
            panel.orderFront(nil)
        }
    }

    func finish() {
        guard active else { return }
        announce?("Shortcut Help off.")
        announce = nil
        prefix = nil
        consumed.removeAll()
        panel?.orderOut(nil)
        panel = nil
    }

    func lostFocus() {
        prefix = nil
        consumed.removeAll()
    }

    func handle(_ event: NSEvent, window: NSWindow?, store: ShortcutStore, router: InterfaceShortcuts,
                menus: ApplicationMenus?) -> Bool {
        guard let announce else { return false }
        if event.type == .keyUp {
            if prefix?.code == event.keyCode { prefix = nil }
            return consumed.remove(event.keyCode) != nil
        }
        guard event.type == .keyDown else { return false }
        // VoiceOver navigation must always reach the screen reader. A key being
        // composed or typed into a field still belongs to that field.
        if event.modifierFlags.contains([.control, .option]) { return false }
        if event.keyCode == 53 { finish(); return true }
        let chord = ShortcutChord(event: event)
        if let field = window?.firstResponder as? NSTextView,
           field.hasMarkedText() || chord?.availableDuringTextEntry != true { return false }
        consumed.insert(event.keyCode)
        guard !event.isARepeat else { return true }
        guard let chord else { announce("No editor shortcut."); return true }
        let owner = window.map { router.context(for: $0) } ?? "Application"
        let heading = owner + ". " + chord.spokenLabel + ". "
        var targets = store.matchingTargets(for: chord, event: event)
        if let prefix, let held = store.heldCommand(for: chord, event: event, heldKey: prefix.key) {
            targets = [ShortcutTarget(held)]
        }
        var suffix = ""
        if store.isHeldKey(chord) {
            prefix = (chord.key, event.keyCode)
            let combinations = store.active.bindings.flatMap { id, keys -> [String] in
                guard let target = ShortcutTarget(id: id) else { return [] }
                return keys.filter { $0.heldKey == chord.key }.map { $0.spokenLabel + ", " + target.title }
            }
            suffix = " " + combinations.sorted().joined(separator: ". ") + "."
        }
        if ShortcutStore.isReserved(chord) {
            announce(heading + "Reserved by macOS.")
        } else if window?.windowController is SettingsWindowController,
                  let target = targets.first(where: { $0.applies(toScope: owner) && SettingsControlShortcuts.destinations[$0] != nil }),
                  let index = SettingsControlShortcuts.destinations.index(forKey: target) {
            let destination = SettingsControlShortcuts.destinations[index].key
            announce(heading + destination.title + ". Available." + suffix)
        } else if let window, targets.contains(where: { $0.routesInScope(owner) }),
                  let action = InterfaceShortcuts.match(targets, in: router.controls(in: window)) {
            let status = action.enabled ? ". Available." : ". Disabled." + (action.disabledHelp.map { " " + $0 } ?? "")
            announce(heading + action.target.title + status + suffix)
        } else if let command = targets.compactMap({ EditorCommand(rawValue: $0.id) }).first {
            let reason = menus?.unavailableReason(command, in: window)
            announce(heading + command.title + ". " + (reason ?? "Available.") + suffix)
        } else if let target = targets.first {
            announce(heading + target.title + ". Open the matching window or menu." + suffix)
        } else {
            announce(heading + "Unassigned." + suffix)
        }
        return true
    }
}

struct ShortcutHelpMessage: View {
    let message: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message).font(.body).fixedSize(horizontal: false, vertical: true)
            Text("Escape exits Shortcut Help").font(.callout).foregroundStyle(.secondary)
        }.padding(16).frame(width: 460, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The same generated practice sound can be recreated on any Mac without
/// opening a private file or requiring a microphone or speech model.
enum KeyboardPractice {
    @concurrent static func sound() async throws -> AudioClip {
        let rate = 48_000
        let pitches = [220.0, 277.18, 329.63, 440.0, 329.63, 277.18, 246.94, 220.0]
        var notes = [Float]()
        for pitch in pitches {
            try Task.checkCancellation()
            for frame in 0..<rate {
                let time = Double(frame) / Double(rate)
                let phase = 2 * Double.pi * pitch * time
                let envelope = min(1, time * 200) * max(0, 1 - time * 1.25)
                notes.append(Float(0.25 * envelope * sin(phase + 1.8 * envelope * sin(phase * 2))))
            }
        }
        var clip = try AudioClip(samples: [notes, notes], sampleRate: Double(rate))
        clip.cuePoints = pitches.indices.map { .init(frame: $0 * rate, name: "Note " + String($0 + 1)) }
        clip.namedRanges = [2, 5].compactMap { .init(name: "Note " + String($0 + 1), frames: ($0 * rate)..<(($0 + 1) * rate)) }
        return clip
    }
}
