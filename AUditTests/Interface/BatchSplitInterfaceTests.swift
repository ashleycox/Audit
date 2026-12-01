import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct BatchSplitInterfaceTests {
    @Test func durationShortcutSelectsTheSameModeAndRespectsBusyState() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let job = ToolWork()
        let setup = BatchSplitSetup(job: job, announce: { _ in })
        let window = makeWindow(job: job, setup: setup)
        defer { window.close() }
        let router = InterfaceShortcuts()
        // Find the controls through shortcut discovery in the hosted window. This checks the same activation
        // and disabled state that an assigned keyboard shortcut observes.
        let durationChoice = try action("byDuration", in: window, router: router)
        let start = try action("start", in: window, router: router)
        #expect(!start.perform())
        #expect(try !action("preview", in: window, router: router).perform())
        _ = try action("inputs", in: window, router: router, verb: "Focus")
        _ = try action("count", in: window, router: router, verb: "Focus")

        let store = ShortcutStore(defaults: defaults)
        let chord = ShortcutChord("f16", [.option, .command])
        try store.assign(chord, to: durationChoice.target)
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: chord.menuKey,
            charactersIgnoringModifiers: chord.menuKey, isARepeat: false, keyCode: 106))
        try #require(router.handle(event, store: store, keyWindow: window))
        #expect(setup.mode == .duration)
        await Task.yield()
        _ = try action("duration", in: window, router: router, verb: "Focus")
        try #require(action("snap", in: window, router: router).perform())
        #expect(setup.snapToSilence)
        await Task.yield()
        _ = try action("searchSeconds", in: window, router: router, verb: "Focus")
        try #require(action("byCues", in: window, router: router).perform())
        #expect(setup.mode == .cues)
        #expect(setup.options(locale: .current)?.silence == nil)
        let countChoice = try action("byCount", in: window, router: router)
        try #require(countChoice.perform())
        #expect(setup.mode == .count)

        setup.showingResults = true
        job.running = true
        let source = URL(filePath: "/Recordings/Interview.wav")
        setup.progress = .init(file: source, fileNumber: 1, fileCount: 1, piecesWritten: 1, pieceCount: 30)
        await Task.yield()
        _ = try action("cancel", in: window, router: router)
        #expect(!router.handle(event, store: store, keyWindow: window))
        #expect(setup.mode == .count && !window.isVisible)
    }

    @Test func previewShowsCuesAndNamesSheetExposesItsFieldsAndApplyAction() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try await cueRecordings(in: folder)
        let job = ToolWork()
        let setup = BatchSplitSetup(job: job, announce: { _ in })
        setup.addFiles(files)
        setup.mode = .cues
        let window = makeWindow(job: job, setup: setup)
        defer { window.close() }
        let router = InterfaceShortcuts()
        _ = try action("names", in: window, router: router)
        try #require(action("preview", in: window, router: router).perform())
        let operation = try #require(job.operation)
        await operation.value
        window.setContentSize(.init(width: 480, height: 500))
        await Task.yield()
        _ = try action("previewFiles", in: window, router: router, verb: "Focus")
        _ = try action("previewCuts", in: window, router: router, verb: "Focus")
        _ = try action("listen", in: window, router: router)
        _ = try action("moveCut", in: window, router: router)
        #expect(try !action("stopListening", in: window, router: router).perform())
        #expect(setup.preview?.entries.first?.cutName(at: 1) == "Chapter two")
        #expect(setup.previewSummary == "1 file ready. 1 file needs attention.")
        try captureQualityWindow(window, name: "batch-split-preview-compact-light", appearance: .aqua, includesTitlebar: true)
        window.setContentSize(.init(width: 1000, height: 680))
        try captureQualityWindow(window, name: "batch-split-preview-expanded-dark", appearance: .darkAqua, includesTitlebar: true)
        try #require(action("trash", in: window, router: router).perform())
        #expect(setup.trashOriginals)
        setup.selectedPreviewFile = files[1]
        #expect(!setup.canListen)
        await Task.yield()
        #expect(try !action("listen", in: window, router: router).perform())
        #expect(try !action("moveCut", in: window, router: router).perform())

        let scope = BatchSplitShortcuts.namesScope
        var applied: BatchSplit.Naming?
        let names = BatchSplitNamesView(naming: .init(folderSuffix: "Chapters", piecePrefix: "Section")) { applied = $0 }
        let sheet = NSWindow(contentViewController: ShortcutSurface.hosting(names.background(Color(nsColor: .windowBackgroundColor))))
        sheet.styleMask = [.titled]
        sheet.isReleasedWhenClosed = false
        defer { sheet.close() }
        sheet.setContentSize(.init(width: 420, height: 166))
        _ = try action("folderSuffix", in: sheet, router: router, scope: scope, verb: "Focus")
        _ = try action("piecePrefix", in: sheet, router: router, scope: scope, verb: "Focus")
        try #require(action("applyNames", in: sheet, router: router, scope: scope).perform())
        #expect(applied == .init(folderSuffix: "Chapters", piecePrefix: "Section"))
        try captureQualityWindow(sheet, name: "batch-split-names-dark", appearance: .darkAqua)
        #expect(!window.isVisible && !sheet.isVisible)
    }

    @Test func moveCutSheetControlsValidatePositionAndConvertSecondsToFrames() async throws {
        let cut = BatchSplitSetup.CutAdjustment(file: URL(filePath: "/Recordings/Community radio interview.wav"),
                                                number: 2, frame: 24_000, allowedFrames: 12_001...47_999,
                                                sampleRate: 48_000)
        var moved: Int?
        let view = BatchSplitMoveCutView(cut: cut, cancel: {}) { moved = $0 }
            .environment(\.locale, Locale(identifier: "en_US"))
            .background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.styleMask = [.titled]
        window.setContentSize(.init(width: 420, height: 197))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let router = InterfaceShortcuts()
        let scope = BatchSplitShortcuts.moveCutScope
        #expect(try !action("applyMove", in: window, router: router, scope: scope).perform())
        _ = try action("cutFrames", in: window, router: router, scope: scope)
        _ = try action("cancelMove", in: window, router: router, scope: scope)
        try captureQualityWindow(window, name: "batch-split-move-frames-light", appearance: .aqua)
        try #require(action("cutSeconds", in: window, router: router, scope: scope).perform())
        await Task.yield()
        try #require(action("cutPosition", in: window, router: router, scope: scope, verb: "Focus").perform())
        let editor = try #require(window.firstResponder as? NSTextView)
        func type(_ value: String) {
            editor.insertText(value, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        }
        type("1.1")
        #expect(try !action("applyMove", in: window, router: router, scope: scope).perform())
        type("0.75")
        try captureQualityWindow(window, name: "batch-split-move-seconds-dark", appearance: .darkAqua)
        try #require(action("applyMove", in: window, router: router, scope: scope).perform())
        #expect(moved == 36_000 && !window.isVisible)
    }

    @concurrent private func cueRecordings(in folder: URL) async throws -> [URL] {
        let first = folder.appending(path: "Community radio interview and field notes from Thursday.wav")
        let second = folder.appending(path: "Studio interview.wav")
        var audio = try AudioClip.silence(frames: 8_000, sampleRate: 8_000, channels: 1)
        audio.cuePoints = [.init(frame: 2_000, name: "Chapter two"), .init(frame: 4_000, name: "Chapter three")]
        try AudioFiles.write(audio, to: first)
        audio.cuePoints = []
        try AudioFiles.write(audio, to: second)
        return [first, second]
    }

    @Test func resultsUseTheirOwnListAndBackToSetupActions() throws {
        let job = ToolWork()
        let setup = BatchSplitSetup(job: job, announce: { _ in })
        let source = URL(filePath: "/Recordings/Interview.wav")
        setup.inputs = [source]
        setup.showingResults = true
        // Populate the results model directly to exercise its own focus and navigation actions without
        // running a file split or a Finder reveal.
        setup.finish(.init(failures: [.init(file: source, message: "The file is too short.")]))
        let window = makeWindow(job: job, setup: setup)
        defer { window.close() }
        let router = InterfaceShortcuts()
        _ = try action("results", in: window, router: router, verb: "Focus")
        let reveal = try action("reveal", in: window, router: router)
        #expect(!reveal.perform())
        let back = try action("back", in: window, router: router)
        try #require(back.perform())
        #expect(!setup.showingResults && setup.inputs == [source])
    }

    @Test func trashConfirmationShortcutsActOnlyInTheConfirmation() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let job = ToolWork()
        let setup = BatchSplitSetup(job: job, announce: { _ in })
        let main = makeWindow(job: job, setup: setup)
        defer { main.close() }

        var pressed: [String] = []
        let confirmation = BatchSplitTrashConfirmation(cancel: { pressed.append("cancelTrash") },
                                                      confirm: { pressed.append("confirmTrash") })
        let sheet = NSWindow(contentViewController: ShortcutSurface.hosting(confirmation.background(Color(nsColor: .windowBackgroundColor))))
        sheet.styleMask = [.titled]
        sheet.isReleasedWhenClosed = false
        defer { sheet.close() }
        sheet.setContentSize(.init(width: 420, height: 144))
        let scope = BatchSplitShortcuts.confirmationScope
        let router = InterfaceShortcuts()
        let store = ShortcutStore(defaults: defaults)
        for (name, key, keyCode) in [("cancelTrash", "f17", UInt16(64)), ("confirmTrash", "f18", UInt16(79))] {
            let command = try action(name, in: sheet, router: router, scope: scope)
            let chord = ShortcutChord(key, [.option, .command])
            try store.assign(chord, to: command.target)
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
                timestamp: 0, windowNumber: 0, context: nil, characters: chord.menuKey, charactersIgnoringModifiers: chord.menuKey,
                isARepeat: false, keyCode: keyCode))
            #expect(!router.handle(event, store: store, keyWindow: main))
            try #require(router.handle(event, store: store, keyWindow: sheet))
        }
        #expect(pressed == ["cancelTrash", "confirmTrash"])
        try captureQualityWindow(sheet, name: "batch-split-trash-confirmation-light", appearance: .aqua)
        try captureQualityWindow(sheet, name: "batch-split-trash-confirmation-dark", appearance: .darkAqua)
        #expect(!sheet.isVisible && !main.isVisible)
    }

    @Test func rendersBatchSplitSetupProgressAndResultsAtTheMinimumAndDefaultSize() async throws {
        guard ProcessInfo.processInfo.environment["AUDIT_QUALITY_IMAGES"] != nil else { return }
        let job = ToolWork()
        let setup = BatchSplitSetup(job: job, announce: { _ in })
        let window = makeWindow(job: job, setup: setup)
        defer { window.close() }

        window.setContentSize(.init(width: 480, height: 500))
        try captureQualityWindow(window, name: "batch-split-empty-light", appearance: .aqua, includesTitlebar: true)

        let source = URL(filePath: "/Recordings/Community radio interview and field notes from the Thursday evening broadcast.wav")
        let other = URL(filePath: "/Recordings/Studio interview.wav")
        setup.inputs = [source, other]
        setup.selectedInput = source
        setup.mode = .duration
        setup.snapToSilence = true
        await Task.yield()
        try captureQualityWindow(window, name: "batch-split-duration-dark", appearance: .darkAqua, includesTitlebar: true)

        job.running = true
        setup.showingResults = true
        setup.progress = .init(file: source, fileNumber: 1, fileCount: 2, piecesWritten: 13, pieceCount: 30)
        window.setContentSize(.init(width: 580, height: 560))
        await Task.yield()
        try captureQualityWindow(window, name: "batch-split-progress-light", appearance: .aqua, includesTitlebar: true)

        job.running = false
        setup.finish(.init(completed: [.init(file: source, folder: URL(filePath: "/Output/Community radio interview parts"),
                                             pieceCount: 30, originalTrashed: true)],
                           failures: [.init(file: other, message: "The file is too short to make two pieces at the selected duration.")]))
        window.setContentSize(.init(width: 480, height: 500))
        await Task.yield()
        try captureQualityWindow(window, name: "batch-split-results-dark", appearance: .darkAqua, includesTitlebar: true)
        #expect(!window.isVisible)
    }

    private func makeWindow(job: ToolWork, setup: BatchSplitSetup) -> NSWindow {
        let view = BatchSplitAudioView(job: job, setup: setup, chooseOutputFolder: { _ in })
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.title = BatchSplitShortcuts.scope
        window.identifier = .init("AUdit.Surface." + BatchSplitShortcuts.scope)
        window.contentMinSize = .init(width: 480, height: 500)
        window.setContentSize(.init(width: 580, height: 560))
        return window
    }

    private func action(_ name: String, in window: NSWindow, router: InterfaceShortcuts,
                        scope: String = BatchSplitShortcuts.scope, verb: String = "Activate") throws -> InterfaceShortcuts.Action {
        window.contentView?.layoutSubtreeIfNeeded()
        let target = ShortcutTarget(kind: "control", context: scope, name: "batchSplit." + name, action: verb)
        try #require(BatchSplitShortcuts.targets.contains(target))
        let actions = router.controls(in: window)
        return try #require(actions.first { $0.target == target }, "Available controls: \(actions.map(\.target))")
    }
}
