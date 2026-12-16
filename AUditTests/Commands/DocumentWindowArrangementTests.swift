import AppKit
import Testing
@testable import AUdit

@MainActor struct DocumentWindowArrangementTests {
    private typealias Layout = DocumentWindowArrangement

    @Test func tilesUseTheVisibleFrameAndRespectMinimumSizes() {
        // Model a secondary display with a negative horizontal origin and nonzero bottom edge.
        // Tiled windows must fit inside that display's visible frame.
        let area = NSRect(x: -1440, y: 92, width: 1440, height: 900)
        let window = Layout.Window(size: NSSize(width: 800, height: 600), minimum: NSSize(width: 420, height: 320))
        let pair = [window, window]
        let rows = Layout.frames(.horizontal, windows: pair, within: area)
        #expect(rows[0] == NSRect(x: -1440, y: 542, width: 1440, height: 450))
        #expect(rows[1].maxY == rows[0].minY)
        let columns = Layout.frames(.vertical, windows: pair, within: area)
        #expect(columns[0] == NSRect(x: -1440, y: 92, width: 720, height: 900))
        #expect(columns[1].minX == columns[0].maxX)
        for style in [Layout.Style.horizontal, .vertical] {
            let grid = Layout.frames(style, windows: .init(repeating: window, count: 4), within: area)
            for (i, frame) in grid.enumerated() {
                #expect(area.contains(frame))
                #expect(frame.width >= 420 && frame.height >= 320)
                #expect(!grid.dropFirst(i + 1).contains { $0.intersects(frame) })
            }
        }
    }

    @Test func crowdedScreenCascadesWithReachableTitleBars() {
        let area = NSRect(x: 100, y: 40, width: 750, height: 550)
        let window = Layout.Window(size: NSSize(width: 1000, height: 700), minimum: NSSize(width: 420, height: 320))
        let windows = [window, window, window, window]
        let cascade = Layout.frames(.cascade, windows: windows, within: area)
        #expect(Layout.frames(.horizontal, windows: windows, within: area) == cascade)
        #expect(Set(cascade.map(\.minX)).count == windows.count)
        #expect(cascade.allSatisfy { area.contains($0) && $0.width >= 420 && $0.height >= 320 })
    }

    @Test func arrangesNativeDocumentWindowsWithoutMovingUtilityWindowsOrChangingLevels() throws {
        let document = SoundDocument()
        let base = try #require(NSScreen.main).visibleFrame
        let size = NSSize(width: 480, height: 350)
        let windows = (0..<3).map { index in
            let window = NSWindow(contentRect: NSRect(origin: base.origin, size: size), styleMask: [.titled, .resizable, .closable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            if index < 2 { document.addWindowController(NSWindowController(window: window)) }
            window.orderBack(nil)
            return window
        }
        defer { windows.forEach { $0.close() } }
        windows[1].level = .floating
        let utilityFrame = windows[2].frame
        #expect(Layout.apply(.vertical, windows: windows))
        #expect(windows[0].frame.minX < windows[1].frame.minX)
        #expect(windows[1].level == .floating)
        #expect(windows[2].frame == utilityFrame)
        #expect(!Layout.apply(.vertical, windows: [windows[0], windows[2]]))
    }

    @Test func openingAndClosingDocumentWindowsAutomaticallyRetilesOnlyTheirScreen() async throws {
        let screen = try #require(NSScreen.main)
        var enabled = false
        var windows: [NSWindow] = []
        // Supply the candidate windows and enable flag directly. Opening and closing these documents can then
        // exercise automatic tiling without rearranging unrelated owner windows.
        let tiling = AutomaticWindowTiling(enabled: { enabled }, candidates: { windows })
        func makeDocument(on screen: NSScreen) -> (NSDocument, DocumentWindow) {
            let doc = SoundDocument()
            let area = screen.visibleFrame
            let window = DocumentWindow(contentRect: NSRect(x: area.minX + 24, y: area.minY + 34, width: 450, height: 320),
                                        styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            window.contentMinSize = NSSize(width: 220, height: 120)
            window.automaticTiling = tiling
            let controller = NSWindowController(window: window)
            controller.shouldCascadeWindows = false
            doc.addWindowController(controller)
            windows.append(window)
            return (doc, window)
        }
        let (firstDocument, first) = makeDocument(on: screen)
        firstDocument.showWindows()
        var otherDocument: NSDocument?
        var otherFrame: NSRect?
        if let other = NSScreen.screens.first(where: { $0 != screen }) {
            let (doc, window) = makeDocument(on: other)
            otherDocument = doc
            doc.showWindows()
            otherFrame = window.frame
        }
        let (secondDocument, second) = makeDocument(on: screen)
        defer {
            enabled = false
            firstDocument.close()
            secondDocument.close()
            otherDocument?.close()
            windows.removeAll()
        }
        await tiling.pendingUpdate?.value
        let original = first.frame
        #expect(original != screen.visibleFrame)
        enabled = true
        first.makeKeyAndOrderFront(nil)
        await tiling.pendingUpdate?.value
        #expect(first.frame == original)
        second.level = .floating
        secondDocument.showWindows()
        await tiling.pendingUpdate?.value
        #expect(!first.frame.intersects(second.frame))
        #expect(first.frame.union(second.frame) == screen.visibleFrame)
        #expect(first.frame.width == screen.visibleFrame.width)
        #expect(second.level == .floating)
        secondDocument.close()
        await tiling.pendingUpdate?.value
        #expect(first.frame == screen.visibleFrame)
        if let otherDocument { #expect(otherDocument.windowControllers.first?.window?.frame == otherFrame) }
    }

    @Test func tabGroupsMoveAsOneUnit() throws {
        let document = SoundDocument()
        let identifier = UUID().uuidString
        let windows = (0..<3).map { _ in
            let window = NSWindow(contentRect: NSRect(x: 90, y: 90, width: 450, height: 350), styleMask: [.titled, .resizable, .closable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.tabbingIdentifier = identifier
            window.tabbingMode = .disallowed
            document.addWindowController(NSWindowController(window: window))
            window.orderBack(nil)
            return window
        }
        defer { windows.forEach { $0.close() } }
        windows[0].tabbingMode = .preferred
        windows[1].tabbingMode = .preferred
        windows[0].addTabbedWindow(windows[1], ordered: .above)
        let tabs = try #require(windows[0].tabGroup)
        try #require(tabs.windows.count == 2)
        let group = try #require(Layout.groups(in: windows).first)
        #expect(group.count == 2)
        #expect(group.contains(try #require(tabs.selectedWindow)))
        #expect(Layout.apply(.cascade, windows: windows))
        #expect(tabs.windows.count == 2)
    }

    @Test func closeAllWaitsForRecordingAndFinalization() throws {
        _ = NSDocumentController.shared
        let isolated = NSDocumentController(), project = TimelineDocument(), review = DocumentCloseReview()
        isolated.addDocument(project)
        project.makeWindowControllers()
        defer { isolated.removeDocument(project); project.close() }
        let session = try #require(project.session)
        session.recording = true
        #expect(!review.canClose(isolated))
        session.recording = false
        session.busy = true
        #expect(!review.canClose(isolated))
        session.busy = false
        #expect(review.canClose(isolated))
    }

    @Test func nativeCloseReviewCancelsAnUnsavedDocument() async throws {
        _ = NSDocumentController.shared
        let isolated = NSDocumentController(), review = DocumentCloseReview()
        let document = SoundDocument()
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 420, height: 240),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        document.addWindowController(NSWindowController(window: window))
        isolated.addDocument(document)
        window.orderBack(nil)
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
            isolated.removeDocument(document)
            document.close()
        }
        document.updateChangeCount(.changeDone)
        try #require(review.begin(isolated))
        #expect(!review.begin(isolated))
        let deadline = ContinuousClock.now + .seconds(3)
        while window.attachedSheet == nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        let sheet = try #require(window.attachedSheet)
        if let panel = sheet as? NSSavePanel {
            panel.cancel(nil)
        } else {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                   windowNumber: sheet.windowNumber, context: nil, characters: "\u{1B}",
                                                   charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
            #expect(sheet.performKeyEquivalent(with: event))
        }
        while review.active && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(15)) }
        #expect(!review.active && document.isDocumentEdited && isolated.documents.contains(document))
        document.updateChangeCount(.changeCleared)
        try #require(review.begin(isolated))
        let closed = ContinuousClock.now + .seconds(3)
        while review.active && ContinuousClock.now < closed { try await Task.sleep(for: .milliseconds(15)) }
        #expect(!review.active && !window.isVisible)
    }
}
