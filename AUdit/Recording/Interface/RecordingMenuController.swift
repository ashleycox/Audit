import AppKit
import SwiftUI

@MainActor final class RecordingMenuController: NSObject, NSMenuDelegate {
    static let shared = RecordingMenuController()
    static let shortcutTargets: Set<ShortcutTarget> = Set([
        ("Quick Recording", "quickRecording.write", "Write Now"),
        ("Quick Recording", "quickRecording.trigger", "Write audio"),
        ("Quick Recording", "quickRecording.schedule", "Schedule input"),
        ("Quick Recording", "quickRecording.limit", "Limit take to seconds"),
        ("Quick Recording", "quickRecording.pause", "Pause or Resume Recording"),
        ("Quick Recording", "quickRecording.markCue", "Set Recording Marker"),
        ("Quick Recording", "quickRecording.stop", "Stop Recording"),
        ("Quick Recording", "quickRecording.managePresets", "Recording Presets…"),
        ("Quick Recording", "quickRecording.openLatest", "Open Latest Take"),
        ("Quick Recording", "quickRecording.record", "Quick Record"),
        ("AUdit Settings", "quickRecording.newPreset", "New Preset…"),
        ("AUdit Settings", "quickRecording.editPreset", "Edit Preset…"),
        ("AUdit Settings", "quickRecording.deletePreset", "Delete Preset…"),
        ("Recording Preset", "quickRecording.savePreset", "Create or Save Preset")
    ].map { ShortcutTarget(kind: "control", context: $0.0, name: $0.1, action: "Activate", label: $0.2) })
        .union(["level": "Threshold in dBFS", "history": "Keep preceding seconds",
                "duration": "Maximum seconds", "date": "Start input"].map {
            ShortcutTarget(kind: "control", context: "Quick Recording", name: "quickRecording." + $0.key, action: "Focus", label: $0.value)
        })

    let recorder: QuickRecorder
    private let defaults: UserDefaults
    private let documents: () -> [NSDocument]
    private var item: NSStatusItem?
    private var timer: Timer?
    private var icon: NSImage?
    private var displayedActive: Bool?
    private var displayedStatus: String?
    private var controls: NSWindowController?
    private var preferencesObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard, recorder: QuickRecorder? = nil,
         documents: @escaping () -> [NSDocument] = { NSDocumentController.shared.documents }) {
        self.defaults = defaults
        self.recorder = recorder ?? QuickRecorder(defaults: defaults)
        self.documents = documents
    }

    isolated deinit {
        timer?.invalidate()
        if let preferencesObserver { NotificationCenter.default.removeObserver(preferencesObserver) }
        if let item { NSStatusBar.system.removeStatusItem(item) }
    }

    func startObserving() {
        guard preferencesObserver == nil else { return }
        preferencesObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyPreference() }
        }
        applyPreference()
    }

    private func applyPreference() {
        let enabled = defaults.bool(forKey: QuickRecordingPresets.menuBarKey)
        if enabled, item == nil {
            let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let menu = NSMenu()
            menu.delegate = self
            menu.autoenablesItems = false
            statusItem.menu = menu
            item = statusItem
            icon = Self.applicationIcon
            if icon == nil { statusItem.button?.title = "AUdit" }
            updateStatusIcon()
            let clock = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateStatusIcon() }
            }
            timer = clock
            RunLoop.main.add(clock, forMode: .common)
        } else if !enabled, let item {
            timer?.invalidate()
            timer = nil
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
            displayedActive = nil
            displayedStatus = nil
        }
    }

    private func updateStatusIcon() {
        guard let button = item?.button else { return }
        let active = !takes.isEmpty
        if active != displayedActive, let icon {
            displayedActive = active
            button.image = Self.statusImage(icon: icon, active: active)
        }
        let value = active ? "Take in progress" : recorder.error != nil || recorder.message?.isEmpty == false ? "Last take needs attention" : "Ready"
        button.toolTip = HelpTags.enabled(in: defaults) ? "AUdit Recording. \(value)." : nil
        // Update the status button only when the accessible description changes. Polling recorder
        // state can otherwise set the same value many times.
        guard value != displayedStatus else { return }
        displayedStatus = value
        button.setAccessibilityLabel("AUdit Recording")
        button.setAccessibilityValue(value)
    }

    static func statusImage(icon: NSImage, active: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { bounds in
            icon.draw(in: bounds)
            if active {
                NSColor.white.setFill()
                NSBezierPath(ovalIn: NSRect(x: 11, y: 0, width: 7, height: 7)).fill()
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn: NSRect(x: 12, y: 1, width: 5, height: 5)).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    static var applicationIcon: NSImage? {
        Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // Rebuild controls from the current take summaries each time the menu opens. With exactly
        // one active take, expose its controls immediately.
        let active = takes
        if let take = active.first, active.count == 1 { populate(menu, for: take) }
        else if !active.isEmpty {
            for take in active {
                let submenu = NSMenu(title: take.title)
                populate(submenu, for: take)
                let item = NSMenuItem(title: take.title, action: nil, keyEquivalent: "")
                item.submenu = submenu
                menu.addItem(item)
            }
        } else {
            if let notice = recorder.error ?? recorder.message, !notice.isEmpty {
                let item = NSMenuItem(title: notice, action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
            menu.addItem(action(.quickRecord))
        }
        menu.addItem(.separator())
        menu.addItem(action(.showQuickRecording))
        menu.addItem(action(.openLatestTake))
        menu.addItem(action(.manageQuickRecordingPresets))
    }

    func dockMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(action(.quickRecord))
        menu.addItem(action(.openLatestTake))
        return menu
    }

    func ownsControls(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return controls?.window === window
    }

    func canControlQuickTake(_ command: EditorCommand) -> Bool {
        command == .pauseRecording ? recorder.canPause : command == .stopRecording && recorder.canStop
    }

    @discardableResult func controlQuickTake(_ command: EditorCommand) -> Bool {
        guard canControlQuickTake(command) else { return false }
        if command == .pauseRecording { recorder.togglePause() }
        else { stopQuick() }
        return true
    }

    private func populate(_ menu: NSMenu, for take: Take) {
        let label = NSMenuItem(title: take.title, action: nil, keyEquivalent: "")
        let elapsed = Duration.seconds(max(0, take.seconds)).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 1)))
        menu.addItem(label)
        if let source = take.source, !source.isEmpty { menu.addItem(NSMenuItem(title: source, action: nil, keyEquivalent: "")) }
        menu.addItem(NSMenuItem(title: "\(take.state) · \(elapsed)", action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        if let toggle = take.toggle { menu.addItem(action(take.state == "Paused" ? "Resume Recording" : "Pause Recording", perform: toggle)) }
        if let mark = take.mark { menu.addItem(action("Set Recording Marker", perform: mark)) }
        if let stop = take.stop { menu.addItem(action("Stop Recording", perform: stop)) }
        menu.addItem(action("Open Recording", perform: take.show))
    }

    private final class MenuAction {
        let perform: @MainActor () -> Void
        init(_ perform: @escaping @MainActor () -> Void) { self.perform = perform }
    }

    private func action(_ title: String, perform: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(activate(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = MenuAction(perform)
        return item
    }

    private func action(_ command: EditorCommand) -> NSMenuItem {
        let entry = action(command.title) { [weak self] in _ = self?.perform(command) }
        entry.isEnabled = canPerform(command)
        return entry
    }

    @objc private func activate(_ item: NSMenuItem) { (item.representedObject as? MenuAction)?.perform() }

    func canPerform(_ command: EditorCommand) -> Bool {
        switch command {
        case .quickRecord: takes.isEmpty
        case .openLatestTake: !recorder.openingLatest
        case .showQuickRecording, .manageQuickRecordingPresets: true
        default: false
        }
    }

    @discardableResult func perform(_ command: EditorCommand) -> Bool {
        guard canPerform(command) else { return false }
        switch command {
        case .quickRecord:
            guard let preset = QuickRecordingPresets(in: defaults).defaultPreset else {
                showPresets()
                return true
            }
            if let task = recorder.start(preset) {
                Task { [weak self] in if !(await task.value) { self?.showControls() } }
            }
        case .openLatestTake:
            if let task = recorder.openLatest() {
                Task { [weak self] in
                    await task.value
                    if self?.recorder.error != nil { self?.showControls() }
                }
            }
        case .showQuickRecording: showControls()
        case .manageQuickRecordingPresets: showPresets()
        default: return false
        }
        return true
    }

    func finishForQuit() -> Task<Bool, Never>? {
        guard let task = recorder.stop(openWhenFinished: false) else { return nil }
        return Task { [weak self] in
            let finished = await task.value
            if !finished { self?.showControls() }
            return finished
        }
    }

    private func stopQuick() {
        guard let task = recorder.stop() else { return }
        Task { [weak self] in if !(await task.value) { self?.showControls() } }
    }

    private func showPresets() {
        NSApp.activate()
        ApplicationActions.showSettings(.recording, setting: QuickRecordingPresets.libraryKey)
    }

    private func showControls() {
        NSApp.activate()
        if controls == nil {
            let view = QuickRecordingView(recorder: recorder, record: { [weak self] in self?.perform(.quickRecord) },
                                          openLatest: { [weak self] in self?.perform(.openLatestTake) },
                                          managePresets: { [weak self] in self?.showPresets() },
                                          canRecord: { [weak self] in self?.canPerform(.quickRecord) == true })
            let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
            window.identifier = .init("AUdit.Surface.Quick Recording")
            window.title = "Quick Recording"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            controls = NSWindowController(window: window)
        }
        controls?.showWindow(nil)
        controls?.window?.makeKeyAndOrderFront(nil)
    }

    @MainActor private struct Take {
        let title: String
        let source: String?
        let state: String
        let seconds: Double
        var toggle: (@MainActor () -> Void)?
        var mark: (@MainActor () -> Void)?
        var stop: (@MainActor () -> Void)?
        let show: @MainActor () -> Void
    }

    private var takes: [Take] {
        // Collect a take summary from each open document, then include any independent Quick
        // Recording in the same menu inventory.
        var active = documents().compactMap(documentTake)
        if recorder.active {
            var take = Take(title: recorder.preset?.name ?? "Quick Recording", source: recorder.source,
                            state: recorder.phase.rawValue, seconds: recorder.seconds, show: { [weak self] in self?.showControls() })
            if recorder.canPause {
                take.toggle = { [weak recorder] in recorder?.togglePause() }
                take.mark = { [weak recorder] in recorder?.markCue() }
            }
            if recorder.canStop { take.stop = { [weak self] in self?.stopQuick() } }
            active.insert(take, at: 0)
        }
        return active
    }

    private func documentTake(_ document: NSDocument) -> Take? {
        let title = document.displayName ?? "Untitled"
        let show: @MainActor () -> Void = { [weak document] in NSApp.activate(); document?.showWindows() }
        if let session = document.activeTimeline, session.recording || session.finishingRecording || (session.captureStarting && session.status == "Preparing recording") {
            let state = session.finishingRecording ? "Finishing" : (session.captureStarting ? "Preparing" : "Recording")
            var take = Take(title: title, source: session.recordingSource, state: state,
                            seconds: session.recordingSeconds, show: show)
            if session.recording, session.liveCaption != nil {
                take.mark = { [weak session] in if let session { Task { await session.recorder.markCaptionCue() } } }
            }
            if !session.finishingRecording { take.stop = { [weak session] in _ = session?.perform(.stopRecording) } }
            return take
        }
        if let model = WaveRecordingPanel.model(for: document), model.starting || model.active || model.finishing {
            let state = model.starting ? "Preparing" : model.finishing ? "Finishing" : model.paused ? "Paused" : "Recording"
            var take = Take(title: title, source: model.activeSource, state: state, seconds: model.seconds, show: show)
            if model.active {
                take.toggle = { [weak model] in Task { await model?.togglePause() } }
                if model.liveCaption != nil { take.mark = { [weak model] in Task { await model?.markCue() } } }
            }
            if !model.finishing {
                take.stop = { [weak model] in
                            if model?.starting == true { model?.cancel() } else { Task { await model?.stop() } }
                }
            }
            return take
        }
        if let editor = (document as? SoundDocument)?.session, editor.dictation.active {
            let dictation = editor.dictation
            let state: String
            switch dictation.phase {
            case .idle: return nil
            case .starting: state = "Preparing"
            case .recording: state = "Recording"
            case .paused: state = "Paused"
            case .finishing: state = "Finishing"
            }
            var take = Take(title: title, source: dictation.activeSource, state: state,
                            seconds: dictation.recordingSeconds, show: show)
            if dictation.canPerform(.pauseRecording) {
                take.toggle = { [weak editor] in if let editor { editor.dictation.perform(.pauseRecording, in: editor) } }
                if dictation.liveCaption != nil { take.mark = { [weak dictation] in Task { await dictation?.markCue() } } }
            }
            if dictation.canPerform(.stopRecording) {
                take.stop = { [weak editor] in if let editor { editor.dictation.perform(.stopRecording, in: editor) } }
            }
            return take
        }
        return nil
    }
}
