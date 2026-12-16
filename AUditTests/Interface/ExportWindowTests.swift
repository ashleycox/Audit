import AppKit
import Observation
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct ExportWindowTests {
    @Test(.timeLimit(.minutes(1)))
    func deliveryShortcutRunsVerificationAuditionsTheOutputAndReturnsToItsSourceFrame() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let range = 2_000..<6_000
        // Place one detectable peak inside the marked range, away from frame zero. Output verification then
        // has to map the audition position back through the source range offset.
        let signal = (0..<8_000).map { Float($0 == 4_000 ? 0.8 : 0) }
        let audio = try AudioClip(samples: [signal], sampleRate: 48_000)
        let document = SoundDocument()
        let editor = EditorSession(clip: audio, displayName: "Voice",
                                   speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: SilentPlayback())
        document.waveform = editor
        let player = SilentPlayback()
        let preview = ExportPreviewPlayback(player: player)
        let options = MultipleExportOptions(source: .waveform(audio, range, [0]), name: "Voice", initial: .marked,
                                            folder: folder, defaults: defaults, previewPlayback: preview,
                                            sourceNavigation: DeliverySourceNavigation(document: document))
        options.saveDeliverySpecification(.init(maximumTruePeak: -10), for: .wave)
        defer { options.close() }
        var dismissed = false
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(MultipleExportView(options: options) { dismissed = true }))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 660, height: 600))
        let contents = try #require(window.contentView)
        let controls = InterfaceShortcuts()
        func action(_ label: String, verb: String = "Activate") throws -> InterfaceShortcuts.Action {
            contents.layoutSubtreeIfNeeded()
            let actions = controls.controls(in: window)
            let delivery = actions.map(\.target.title).filter { $0.localizedCaseInsensitiveContains("Delivery") || $0.localizedCaseInsensitiveContains("peak") }
            return try #require(actions.first { $0.target.title.hasSuffix(label + " — " + verb) },
                                "Missing \(label) — \(verb). Delivery controls: \(delivery)")
        }
        let toggle = try action("Verify Exported Files")
        #expect(DeliveryVerificationShortcuts.targets.contains(toggle.target))
        #expect(toggle.perform())
        #expect(options.verifyExportedFiles)
        #expect(try action("Delivery Specification…").perform())
        try capture(window, name: "delivery-specification-compact", size: .init(width: 520, height: 400), appearance: .darkAqua)
        try capture(window, name: "delivery-specification-standard", size: .init(width: 660, height: 600), appearance: .aqua)
        let peak = try action("Maximum true peak (dBTP)", verb: "Focus")
        #expect(DeliveryVerificationShortcuts.targets.contains(peak.target))
        #expect(try action("Save Specification").perform())
        await options.waitForReview()
        #expect(try action("Export").perform())
        await options.job.operation?.value
        let report = try #require(options.verificationResults.first)
        #expect(report.sourceFrame == 4_000 && report.flaggedFrame == 2_000)
        try capture(window, name: "delivery-results-compact", size: .init(width: 520, height: 400), appearance: .darkAqua)
        try capture(window, name: "delivery-results-standard", size: .init(width: 660, height: 600), appearance: .aqua)
        try capture(window, name: "delivery-results-large", size: .init(width: 1024, height: 720), appearance: .darkAqua)
        let play = try action("Play Flagged Passage")
        let stop = try action("Stop Flagged Passage")
        #expect(DeliveryVerificationShortcuts.targets.contains(play.target))
        #expect(!stop.perform())
        let store = ShortcutStore(defaults: defaults)
        let chord = ShortcutChord("f16", .option)
        try store.assign(chord, to: play.target)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
            timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: chord.menuKey,
            charactersIgnoringModifiers: chord.menuKey, isARepeat: false, keyCode: 106))
        await withCheckedContinuation { completion in
            player.didStart = { completion.resume() }
            if !controls.handle(key, store: store, keyWindow: window) {
                player.didStart = nil
                completion.resume()
            }
        }
        #expect(player.isRunning && player.clip.frameCount == range.count)
        #expect(try action("Stop Flagged Passage").perform())
        #expect(!player.isRunning)
        #expect(try action("Go to Source Passage").perform())
        #expect(editor.position == 4_000 && dismissed)
    }

    @Test(.timeLimit(.minutes(1)))
    func codecPreviewShortcutSwitchesAtTheSameFrameWithoutAnOutputDirectory() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let signal = (0..<12_000).map { Float(sin(Double($0) * 0.1) * 0.3) }
        let audio = try AudioClip(samples: [signal], sampleRate: 48_000)
        let player = SilentPlayback()
        let audition = ExportPreviewPlayback(player: player)
        let options = MultipleExportOptions(source: .waveform(audio, 0..<0, [0]), name: "Interview", initial: .sound,
                                            folder: nil, defaults: defaults, previewPlayback: audition)
        defer { options.close() }
        options.highlighted = .aac
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(MultipleExportView(options: options, dismiss: {})))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 660, height: 600))
        let contents = try #require(window.contentView)
        let controls = InterfaceShortcuts()
        func action(_ label: String) throws -> InterfaceShortcuts.Action {
            contents.layoutSubtreeIfNeeded()
            return try #require(controls.controls(in: window).first { $0.target.title.hasSuffix(label + " — Activate") })
        }
        func start(_ activate: () -> Bool) async throws {
            try #require(activate())
            await withCheckedContinuation { completion in
                if audition.preparing {
                    withObservationTracking { _ = audition.preparing } onChange: { completion.resume() }
                } else {
                    completion.resume()
                }
            }
        }
        let original = try action("Play Original")
        try await start(original.perform)
        try #require(player.isRunning && player.start == 0 && audition.mode == .original)
        player.elapsedFrames = 650
        let encoded = try action("Play Encoded")
        let store = ShortcutStore(defaults: defaults)
        let chord = ShortcutChord("f16", .option)
        try store.assign(chord, to: encoded.target)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: chord.modifierFlags,
            timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: chord.menuKey,
            charactersIgnoringModifiers: chord.menuKey, isARepeat: false, keyCode: 106))
        try await start { controls.handle(key, store: store, keyWindow: window) }
        try #require(player.isRunning && audition.mode == .encoded)
        #expect(player.start == 650)
        #expect(options.job.operation == nil && options.folder == nil && options.selected == [.wave])
        try capture(window, name: "aac-codec-preview-compact", size: .init(width: 520, height: 400), appearance: .darkAqua)
        try capture(window, name: "aac-codec-preview-standard", size: .init(width: 660, height: 600), appearance: .aqua)
        try capture(window, name: "aac-codec-preview-large", size: .init(width: 1200, height: 800), appearance: .darkAqua)
        #expect(try action("Stop Preview").perform())
        #expect(!player.isRunning && audition.mode == nil)
    }

    @Test func editingAnUncheckedFormatLeavesTheCheckedOutputsAlone() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let audio = try AudioClip(samples: [[0.25]], sampleRate: 48_000)
        let options = MultipleExportOptions(source: .waveform(audio, 0..<1, [0]), name: "Interview", initial: .sound, folder: nil, defaults: defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(MultipleExportView(options: options, dismiss: {})))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 660, height: 600))
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts()
        let edit = try #require(controls.controls(in: window).first { $0.target.title.contains("Edit MP3 settings") && $0.target.title.hasSuffix("Activate") })
        #expect(edit.perform())
        #expect(options.highlighted == .mp3 && options.selected == [.wave])
        view.layoutSubtreeIfNeeded()
        let include = try #require(controls.controls(in: window).first { $0.target.title.contains("Export AIFF") && $0.target.title.hasSuffix("Activate") })
        #expect(include.perform())
        #expect(options.selected == [.wave, .aiff])
        #expect(options.highlighted == .mp3)
        #expect(try options.plan.get().files.map(\.settings.encoding) == [.wave, .aiff])
        let destination = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: destination) }
        options.folder = destination
        await options.waitForReview()
        view.layoutSubtreeIfNeeded()
        let export = try #require(controls.controls(in: window).first { $0.target.title.hasSuffix("Export — Activate") })
        #expect(export.perform())
        await options.job.operation?.value
        #expect(options.job.outputs.compactMap(\.file).map(\.lastPathComponent) == ["Interview.wav", "Interview.aiff"])
        options.job.outputs = []
        try capture(window, name: "compact", size: .init(width: 520, height: 400), appearance: .darkAqua)
        try capture(window, name: "standard", size: .init(width: 660, height: 600), appearance: .aqua)
        try capture(window, name: "large", size: .init(width: 1024, height: 720), appearance: .darkAqua)
    }

    @Test func outputReviewReadsTheDestinationAndNavigatesPastTheFourthRow() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let destination = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: destination) }
        var audio = try AudioClip(samples: [[Float](repeating: 0.25, count: 8)], sampleRate: 48_000)
        audio.cuePoints = (1..<7).map { .init(frame: $0, name: "Verse \($0)") }
        var spoken = ""
        let options = MultipleExportOptions(source: .waveform(audio, 1..<6, [0]), name: "Interview", initial: .sound,
                                            folder: destination, defaults: defaults, announce: { spoken = $0 })
        options.interval = .init(time: .cues, eachInterval: true)
        options.pattern = "{cue_number}-{cue_name}"
        try Data([9]).write(to: destination.appending(path: "1-Beginning.wav"))
        options.collision = .stop
        await options.waitForReview()
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(MultipleExportView(options: options, dismiss: {})))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 660, height: 600))
        let view = try #require(window.contentView)
        func action(_ name: String) throws -> InterfaceShortcuts.Action {
            view.layoutSubtreeIfNeeded()
            return try #require(InterfaceShortcuts().controls(in: window).first { $0.target.title.hasSuffix(name + " — Activate") }, "Missing \(name)")
        }
        #expect(try !action("Export").perform())
        #expect(try action("Review Outputs").perform())
        #expect(try action("Read Export Summary").perform())
        #expect(spoken.contains(destination.path(percentEncoded: false)) && spoken.contains("1 conflict") && spoken.contains("WAV"))
        func table(in view: NSView) -> NSTableView? {
            if let list = view as? NSTableView { return list }
            return view.subviews.lazy.compactMap(table(in:)).first
        }
        let list = try #require(table(in: view))
        #expect(list.numberOfRows == 7)
        list.selectRowIndexes(.init(integer: 3), byExtendingSelection: false)
        let down = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: window.windowNumber, context: nil, characters: "\u{F701}",
                                                 charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125))
        list.keyDown(with: down)
        #expect(list.selectedRow == 4)
        try capture(window, name: "review-compact", size: .init(width: 520, height: 400), appearance: .darkAqua)
        try capture(window, name: "review-standard", size: .init(width: 660, height: 600), appearance: .aqua)
        try capture(window, name: "review-large", size: .init(width: 1200, height: 800), appearance: .darkAqua)
        #expect(try action("Edit Options").perform())
        options.collision = .skip
        await options.waitForReview()
        #expect(try action("Export").perform())
        await options.job.operation?.value
        #expect(options.job.outputs.count == 7 && options.job.outputs.compactMap(\.file).count == 6)
        #expect(try Data(contentsOf: destination.appending(path: "1-Beginning.wav")) == Data([9]))
    }

    @Test func theStemWindowCanPadShortTracksToTheProjectEnd() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let asset = UUID()
        var clip = try AudioClip(samples: [[0.25, 0.5]], sampleRate: 48_000)
        clip.cuePoints = [.init(frame: 1, name: "Verse")]
        let track = TimelineTrack(name: "Voice", regions: [.init(asset: asset, name: "Take", start: 0, source: 0..<2)], format: .mono)
        // The project's retained length exceeds the actual voice clip by three frames. This makes the
        // optional stem padding observable in the written file.
        let project = TimelineProject(tracks: [track, .init(name: "Bed", retainedEnd: 5)], assets: [asset: clip])
        let options = MultipleExportOptions(source: .timeline(project, [track.id], selection: 1..<3), name: "Session",
                                            initial: .stems, folder: folder, defaults: defaults)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(MultipleExportView(options: options, dismiss: {})))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(.init(width: 660, height: 600))
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded()
        let pad = try #require(InterfaceShortcuts().controls(in: window).first { $0.target.title.hasSuffix("End all files at the project end frame — Activate") })
        #expect(pad.perform())
        await options.waitForReview()
        #expect(options.interval.padStems)
        #expect(options.reviewMessage.contains("common end at frame 5"))
        try capture(window, name: "project-stems", size: .init(width: 660, height: 600), appearance: .aqua)
        view.layoutSubtreeIfNeeded()
        let export = try #require(InterfaceShortcuts().controls(in: window).first { $0.target.title.hasSuffix("Export — Activate") })
        #expect(export.perform())
        await options.job.operation?.value
        let url = try #require(options.job.outputs.first?.file)
        #expect(try AudioFiles.read(url).samples(channel: 0, in: 0..<5) == [0.25, 0.5, 0, 0, 0])
        options.interval.time = .cues
        try capture(window, name: "project-cues", size: .init(width: 520, height: 400), appearance: .darkAqua)
    }

    @Test func aMissingSavedFolderDoesNotRedirectTheExportToTheDocumentDirectory() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(Data([1, 2, 3]), forKey: "exportOutputFolder")
        let audio = try AudioClip(samples: [[0.25]], sampleRate: 48_000)
        let options = MultipleExportOptions(source: .waveform(audio, 0..<1, [0]), name: "Interview", initial: .sound,
                                            folder: FileManager.default.temporaryDirectory, defaults: defaults)
        await options.waitForReview()
        #expect(options.folder == nil && options.review == nil && options.savedFolderUnavailable)
        #expect(options.reviewMessage.contains("Choose a folder"))
        options.start()
        #expect(options.job.operation == nil)
    }

    @Test func switchingBetweenChannelsClearsThePreviousManualRoutesForEveryFormat() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let audio = try AudioClip(samples: [[0.1], [0.2], [0.3], [0.4]], sampleRate: 48_000)
        let options = MultipleExportOptions(source: .waveform(audio, 0..<1, [1, 2, 3]), name: "Test", initial: .sound, folder: nil, defaults: defaults)
        options.settings[.wave]?.stereoRouting = [.both, .left, .right, .off]
        options.settings[.flac]?.stereoRouting = [.right, .right, .left, .left]
        // Changing the export range here also changes the source channel set. Manual maps are indexed by that
        // set and must be cleared for every format.
        options.interval.time = .brackets
        #expect(options.settings.values.allSatisfy { $0.stereoRouting == nil })
    }

    @Test func batchAndCueToolsExposeTheEncoderEditor() throws {
        let audio = try AudioClip(samples: [[0.25, 0.5]], sampleRate: 48_000)
        let views: [(String, NSViewController, NSSize)] = [
            ("cue", ShortcutSurface.hosting(CueExportView(clip: audio, cues: [1], name: "Takes", job: ToolWork())), .init(width: 420, height: 300)),
            ("batch", ShortcutSurface.hosting(FileProcessingView(merge: false, disc: false, profile: nil, job: ToolWork())), .init(width: 580, height: 520)),
            ("compact-batch", ShortcutSurface.hosting(FileProcessingView(merge: false, disc: false, profile: nil, job: ToolWork())), .init(width: 420, height: 340)),
            ("single-format", ShortcutSurface.hosting(ExportEncodingPicker(settings: .constant(.init(encoding: .flac))).padding()), .init(width: 420, height: 60))
        ]
        for (name, host, size) in views {
            let window = NSWindow(contentViewController: host)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.setContentSize(size)
            window.contentView?.layoutSubtreeIfNeeded()
            #expect(InterfaceShortcuts().controls(in: window).contains { $0.target.title.contains("Encoder Settings") && $0.target.title.hasSuffix("Activate") })
            try capture(window, name: name, size: size, appearance: .aqua)
        }
    }

    private func capture(_ window: NSWindow, name: String, size: NSSize, appearance: NSAppearance.Name) throws {
        guard let folder = ProcessInfo.processInfo.environment["AUDIT_EXPORT_PREVIEWS"] else { return }
        window.appearance = NSAppearance(named: appearance)
        window.setContentSize(size)
        let view = try #require(window.contentView)
        view.layoutSubtreeIfNeeded()
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try data.write(to: URL(filePath: folder).appending(path: name + ".png"))
    }
}

extension ExportWindowTests {
    @Test func customBroadcastClockExposesOriginAndMetadataOptions() throws {
        let settings = EncoderSettings(encoding: .wave, broadcastMode: .custom, broadcastStart: 48_000)
        let view = Form { EncoderSettingsFields(settings: .constant(settings)) }
            .padding(20).frame(width: 500).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(view))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "WAV Encoder Settings"
        window.setContentSize(window.contentView?.fittingSize ?? .zero)
        window.contentView?.layoutSubtreeIfNeeded()
        let targets = InterfaceShortcuts().controls(in: window).map(\.target)
        #expect(targets.contains { $0.title.contains("Broadcast WAV clock") }, "\(targets.map(\.title))")
        #expect(targets.contains { $0.title.contains("Start frame at output rate") })
        try captureQualityWindow(window, name: "broadcast-clock", appearance: .aqua)
        try captureQualityWindow(window, name: "broadcast-clock-dark", appearance: .darkAqua)
    }
}

extension ExportWindowTests {
    @Test(arguments: [AudioEncoding.mp3, .aac, .alac])
    func compressedChapterControlCanOmitMarkers(_ format: AudioEncoding) async throws {
        let settings = BindingBox(EncoderSettings(encoding: format))
        let fields = Form {
            EncoderSettingsFields(settings: Binding(get: { settings.value }, set: { settings.value = $0 }))
        }.formStyle(.grouped).frame(width: 454, height: 460).background(Color(nsColor: .windowBackgroundColor))
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(fields))
        window.isReleasedWhenClosed = false
        window.setContentSize(.init(width: 454, height: 460))
        defer { window.close() }
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        try captureQualityWindow(window, name: "chapters-" + format.rawValue, appearance: .aqua)
        try captureQualityWindow(window, name: "chapters-" + format.rawValue + "-dark", appearance: .darkAqua)
        let include = try #require(InterfaceShortcuts().controls(in: window).first {
            $0.target.title.contains("Include markers")
        })
        #expect(include.perform())
        #expect(!settings.value.includeCues)
    }

    @MainActor private final class BindingBox {
        var value: EncoderSettings
        init(_ value: EncoderSettings) { self.value = value }
    }
}

extension ExportWindowTests {
    @Test func trimSheetExposesActualRangesAndSplitShortcut() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "audit-demo.m4a")
        let clip = try AudioClip(samples: [(0..<96000).map { Float(sin(Double($0) * 0.05 + sin(Double($0) / 60)) * 0.15) }], sampleRate: 48000)
        try AudioFiles.write(clip, to: url, encoding: .aac)
        var items = try await CompressedEdit.inspect([url])
        items[0].end = 48125
        let job = ToolWork()
        let panel = CompressedEditView(entries: items.map(CompressedEditView.Entry.init), mark: true, job: job)
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(panel))
        window.isReleasedWhenClosed = false
        window.title = CompressedEditView.scope
        window.setContentSize(.init(width: 520, height: 468))
        defer { window.close() }
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        let shortcuts = InterfaceShortcuts()
        let actions = shortcuts.controls(in: window)
        let discovered = Set(actions.map(\.target))
        let missing = CompressedEditView.targets.subtracting(discovered)
        #expect(missing.isEmpty, "Missing \(missing.map(\.title)). Found \(discovered.map(\.title))")
        let remove = try #require(actions.first { $0.target.title.contains("Remove Passage") })
        #expect(!remove.enabled && !remove.perform())
        let split = try #require(actions.first { $0.target.title.contains("Split at End") })
        try #require(split.perform())
        await Task.yield()
        window.contentView?.layoutSubtreeIfNeeded()
        let controls = shortcuts.controls(in: window)
        #expect(controls.contains { $0.target.title.contains("Remove Passage") && $0.enabled })
        #expect(controls.contains { $0.target.title.contains("Save New File") && $0.enabled })
        try captureQualityWindow(window, name: "trim-join", appearance: .aqua)
        window.setContentSize(.init(width: 640, height: 524))
        try captureQualityWindow(window, name: "trim-join-dark", appearance: .darkAqua)
        try AudioFiles.write(clip, to: folder.appending(path: "outro.m4a"), encoding: .aac)
        let merger = FileProcessingView(merge: true, disc: false, profile: nil, job: job, initialFiles: [url, folder.appending(path: "outro.m4a")])
        let main = NSWindow(contentViewController: ShortcutSurface.hosting(merger))
        main.isReleasedWhenClosed = false
        main.title = "File Merger"
        main.setContentSize(.init(width: 420, height: 340))
        defer { main.close() }
        await Task.yield()
        main.contentView?.layoutSubtreeIfNeeded()
        #expect(shortcuts.controls(in: main).contains { $0.target == CompressedEditView.openTarget && $0.enabled })
        try captureQualityWindow(main, name: "file-merger", appearance: .aqua)
        try captureQualityWindow(main, name: "file-merger-dark", appearance: .darkAqua)
    }
}

extension ExportWindowTests {
    @Test func usingASavedSetupChecksItsEncodersAndRetainsTheLocalFolder() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let clip = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 2)
        let options = MultipleExportOptions(source: .waveform(clip, 0..<0, [0, 1]), name: "audit-demo",
                                            initial: .sound, folder: nil, defaults: defaults)
        defer { options.close() }
        options.selected = [.wave, .flac]
        let saved = try ExportSetup(name: "Listening copies", options: options, verification: .automatic)
        defaults.set(try ExportSetup.encoded([saved]), forKey: ExportSetup.key)
        options.selected = [.mp3]
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(MultipleExportView(options: options) {}))
        panel.isReleasedWhenClosed = false
        panel.title = "Export Audio"
        defer { panel.close() }
        func perform(_ name: String) throws {
            panel.contentView?.layoutSubtreeIfNeeded()
            let entries = InterfaceShortcuts().controls(in: panel)
            let action = try #require(entries.first { $0.target.title.hasSuffix(name + " — Activate") })
            #expect(DeliveryVerificationShortcuts.targets.contains(action.target))
            #expect(action.perform())
        }
        panel.setContentSize(.init(width: 660, height: 600))
        try perform("Export Setups…")
        try captureQualityWindow(panel, name: "export-setups", appearance: .aqua)
        panel.setContentSize(.init(width: 520, height: 400))
        try captureQualityWindow(panel, name: "export-setups-compact", appearance: .darkAqua)
        try perform("Use Setup")
        #expect(options.selected == [.wave, .flac] && options.folder == nil)
    }
}

extension ExportWindowTests {
    @Test func aSetupStoresTheMetadataQuestionButForgetsEachAnswer() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var clip = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 4)
        clip.cuePoints = [.init(frame: 20_000, name: "Verse")]
        let options = MultipleExportOptions(source: .waveform(clip, 0..<0, [0, 1, 2, 3]), name: "audit-demo",
                                            initial: .sound, folder: nil, defaults: defaults)
        defer { options.close() }
        options.settings[.wave]?.sampleRate = 44_100
        options.settings[.wave]?.conversionQuality = .high
        options.settings[.wave]?.channels = 2
        options.settings[.wave]?.stereoRouting = [.left, .right, .both, .off]
        options.metadata[.markers] = .ask
        options.metadata[.privateTags] = .omit
        #expect(options.singleFileEncoderIssue != nil)
        options.answers[.markers] = false
        #expect(options.singleFileEncoderIssue == nil)
        #expect(try options.plan.get().files.first?.settings.includeCues == false)
        let setup = try ExportSetup(name: "Listening copies", options: options, verification: .always)
        let copied = try ExportSetup.decode(ExportSetup.encoded([setup]))
        let saved = try #require(copied.first)
        try options.apply(saved)
        #expect(options.metadata[.markers] == .ask && options.singleFileEncoderIssue != nil)
        #expect(options.answers.isEmpty && options.settings[.wave]?.conversionQuality == .high)
        #expect(options.settings[.wave]?.stereoRouting == [.left, .right, .both, .off])
        try inspectEditSheet(ExportMetadataView(options: options), "export-metadata", 660, 505)
    }
}

extension ExportWindowTests {
    @Test func followAChannelFailureAndRetryOnlyThatFormat() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 1)
        let options = MultipleExportOptions(source: .waveform(clip, 0..<0, [0]), name: "audit-demo",
                                            initial: .sound, folder: folder, defaults: defaults)
        defer { options.close() }
        options.selected = [.wave, .aiff]
        options.highlighted = .mp3
        options.saveDeliverySpecification(.init(channels: 2), for: .aiff)
        options.verifyExportedFiles = true
        options.pattern = "{track_name}"
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(MultipleExportView(options: options) {}))
        panel.title = "Export Audio"
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setContentSize(.init(width: 660, height: 600))
        func perform(_ label: String) throws {
            panel.contentView?.layoutSubtreeIfNeeded()
            let actions = InterfaceShortcuts().controls(in: panel)
            let action = try #require(actions.first { $0.target.title.hasSuffix(label + " — Activate") },
                                      "\(actions.map(\.target.title))")
            #expect(action.perform())
        }
        await options.waitForReview()
        try perform("Export")
        await options.job.operation?.value
        #expect(options.canRetry && !options.retrying)
        let succeeded = try #require(options.review?.rows.first { $0.outcome?.status == "Verified" })
        let failed = try #require(options.review?.rows.first { $0.outcome?.failed == true })
        #expect(failed.file.settings.encoding == .aiff && failed.url.lastPathComponent == "audit-demo.aiff")
        let previous = try AudioFiles.WrittenFileIdentity(at: succeeded.url)
        try perform("Review Failed Only")
        await options.waitForReview()
        #expect(options.review?.rows.count == 1 && options.retrying)
        try perform("Edit Options")
        options.settings[.aiff]?.channels = 2
        await options.waitForReview()
        try perform("Retry Failed")
        await options.job.operation?.value
        #expect(options.verificationResults.count == 1 && options.verificationResults.first?.findings.isEmpty == true)
        #expect(!options.canRetry)
        #expect(options.job.outputs.compactMap(\.file).map(\.lastPathComponent) == ["audit-demo (2).aiff"])
        #expect(options.review?.rows.first?.relativePath == "audit-demo (2).aiff")
        #expect(try AudioFiles.WrittenFileIdentity(at: succeeded.url) == previous)
        #expect(try AudioFiles.read(failed.url).channelCount == 1)
    }

    @Test func activityReviewReopensFailedOutputsWithoutWritingAnotherFile() async throws {
        let domain = UUID().uuidString, folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let defaults = try #require(UserDefaults(suiteName: domain))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let document = SoundDocument()
        defer {
            ActivityLedger.shared.clear(ActivityLedger.shared.entries(for: document))
            document.close()
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: folder)
        }
        let clip = try AudioClip.silence(frames: 2400, sampleRate: 48_000, channels: 1)
        let options = MultipleExportOptions(source: .waveform(clip, 0..<0, [0]), name: "audit-demo",
                                            initial: .sound, folder: folder, defaults: defaults,
                                            sourceNavigation: DeliverySourceNavigation(document: document))
        let host = ShortcutSurface.hosting(MultipleExportView(options: options) {})
        let panel = NSWindow(contentViewController: host)
        panel.isReleasedWhenClosed = false
        panel.setContentSize(.init(width: 660, height: 600))
        defer { options.close(); panel.close() }
        panel.contentView?.layoutSubtreeIfNeeded()
        options.selected = [.wave, .aiff]
        options.verifyExportedFiles = true
        options.saveDeliverySpecification(.init(channels: 2), for: .aiff)
        await options.waitForReview()
        options.start()
        await options.job.operation?.value
        let row = try #require(ActivityLedger.shared.entries(for: document).first)
        #expect(row.state == .attention && row.outputs.count == 2 && row.canRetry)
        let previous = try row.outputs.map { try AudioFiles.WrittenFileIdentity(at: $0) }
        panel.contentView?.layoutSubtreeIfNeeded()
        row.retry()
        await options.waitForReview()
        panel.contentView?.layoutSubtreeIfNeeded()
        let controls = InterfaceShortcuts().controls(in: panel)
        #expect(controls.contains { $0.target.title.hasSuffix("Edit Options — Activate") })
        #expect(options.retrying && options.review?.rows.count == 1 && !row.canRetry)
        #expect(try row.outputs.map { try AudioFiles.WrittenFileIdentity(at: $0) } == previous)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test func exportReviewAndLivePreferenceExampleUseOnlySyntheticAudio() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var clip = try AudioClip.silence(frames: 96_000, sampleRate: 48_000, channels: 2)
        clip.cuePoints = [.init(frame: 24_000, name: "Intro"), .init(frame: 48_000, name: "Verse")]
        let options = MultipleExportOptions(source: .waveform(clip, 0..<0, [0, 1]), name: "audit-demo",
                                            initial: .sound, folder: URL(fileURLWithPath: "/tmp"), defaults: defaults)
        defer { options.close() }
        options.interval = .init(time: .cues, eachInterval: true)
        options.pattern = "{format}/{marker_number} {marker_name}"
        options.selected = [.wave, .flac]
        options.highlighted = .mp3
        options.verifyExportedFiles = true
        await options.waitForReview()
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(MultipleExportView(options: options) {}))
        panel.title = "Export Audio"
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setContentSize(.init(width: 660, height: 600))
        panel.setContentSize(.init(width: 660, height: 728))
        try captureQualityWindow(panel, name: "export-formats", appearance: .aqua)
        options.highlighted = .wave
        panel.setContentSize(.init(width: 744, height: 786))
        try captureQualityWindow(panel, name: "export", appearance: .aqua)
        try inspectEditSheet(FilesExportSettings(defaults: defaults), "settings-files", 680, 688)
        panel.setContentSize(.init(width: 660, height: 600))
        let control = try #require(InterfaceShortcuts().controls(in: panel).first { $0.target.title.hasSuffix("Review Outputs — Activate") })
        #expect(control.perform())
        try captureQualityWindow(panel, name: "export-review", appearance: .aqua)
        panel.setContentSize(.init(width: 520, height: 400))
        try captureQualityWindow(panel, name: "export-review-compact", appearance: .darkAqua)
        let example = ExportConversionExample(settings: EncoderSettings(encoding: .wave, channels: 2), pattern: "{format}/{track_name}")
        #expect(example.filename == "WAV/audit-demo.wav")
        try inspectEditSheet(Form { example }.formStyle(.grouped), "export-example", 420, 245)
    }
}

extension ExportWindowTests {
    @Test func singleFileExportEditsALiteralNameAndPreservesTheRangeAndEncoding() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let clip = try AudioClip.silence(frames: 96_000, sampleRate: 48_000, channels: 2)
        let options = MultipleExportOptions(source: .waveform(clip, 24_000..<48_000, [0, 1]), name: "audit-demo",
                                            initial: .sound, folder: URL(filePath: "/tmp"), defaults: defaults, singleFile: true)
        defer { options.close() }
        let window = NSWindow(contentViewController: ShortcutSurface.hosting(MultipleExportView(options: options) {}, sizing: []))
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(MultipleExportWindow.sizes.compact)
        options.panel = window
        let router = InterfaceShortcuts()
        func visible(_ id: String) throws -> InterfaceShortcuts.Action {
            window.contentView?.layoutSubtreeIfNeeded()
            let verb = id == "export.fileName" ? "Focus" : "Activate"
            let item = try #require(router.visibleControls(in: window).first { $0.target.controlName == id && $0.target.controlAction == verb }, "\(id)")
            #expect(DeliveryVerificationShortcuts.targets.contains(item.target))
            return item
        }
        await options.waitForReview()
        #expect(try visible("export.fileName").enabled)
        #expect(try visible("export.format").enabled)
        #expect(try visible("export.start").enabled)
        #expect(try options.plan.get().files.map(\.relativePath) == ["audit-demo.wav"])
        try captureQualityWindow(window, name: "export-single", appearance: .aqua)
        window.setContentSize(.init(width: 520, height: 320))
        try captureQualityWindow(window, name: "export-single-dark", appearance: .darkAqua)
        options.selectFormat(.mp3)
        options.interval.time = .brackets
        await options.waitForReview()
        try captureQualityWindow(window, name: "export-selection", appearance: .aqua)
        window.setContentSize(.init(width: 820, height: 560))
        try captureQualityWindow(window, name: "export-selection-large", appearance: .accessibilityHighContrastDarkAqua)
        #expect(try visible("export.fileName").perform())
        let field = try #require(window.firstResponder as? NSTextView)
        field.insertText("Take {format}.mp3", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
        await options.waitForReview()
        let plan = try options.plan.get()
        #expect(plan.files.map(\.relativePath) == ["Take {format}.mp3"])
        #expect(plan.items.first?.range == 24_000..<48_000)
        #expect(try visible("export.advanced").perform())
        #expect(try visible("export.include.flac").perform())
        #expect(window.contentView?.bounds.size == .init(width: 820, height: 560))
        #expect(options.selected == [.mp3, .flac])
        #expect(try visible("export.advanced").perform())
        #expect(options.selected == [.mp3, .flac])
        #expect(try options.plan.get().files.count == 2)
        #expect(!router.visibleControls(in: window).contains { $0.target.controlName == "export.format" })
        options.selectFormat(.flac)
        options.fileName = "folder/take"
        #expect((try? options.plan.get()) == nil && options.review == nil)
        options.fileName = ""
        #expect((try? options.plan.get()) == nil && options.review == nil)
        options.pattern = "edits/{track_name}"
        #expect(try options.plan.get().files.map(\.relativePath) == ["edits/audit-demo Selection.flac"])
        options.fileName = "Final"
        #expect(try options.plan.get().files.map(\.relativePath) == ["edits/Final.flac"])
    }
}

extension ExportWindowTests {
    @Test func commandExportRevalidatesTheSavedSelectionInTheOriginatingWindow() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let clip = try AudioClip.silence(frames: 48_000, sampleRate: 48_000, channels: 1)
        let editor = EditorSession(clip: clip, displayName: "audit-demo",
                                   speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: SilentPlayback())
        let document = SoundDocument()
        document.waveform = editor
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 580, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let controller = NSWindowController(window: window)
        document.addWindowController(controller)
        defer { document.removeWindowController(controller); window.close() }
        #expect(!MultipleExportWindow.canShow(in: nil, format: .mp3))
        #expect(MultipleExportWindow.canShow(in: window, format: .mp3))
        let options = MultipleExportOptions(source: .waveform(clip, 20..<60, [0]), name: "audit-demo",
                                            initial: .marked, folder: nil, defaults: defaults, singleFile: true)
        defer { options.close() }
        options.selectFormat(.mp3)
        let setup = try ExportSetup(name: "Selection", options: options, verification: .never)
        editor.select(0..<0)
        #expect(!MultipleExportWindow.canShow(in: window, setup: setup))
        editor.select(100..<200)
        #expect(MultipleExportWindow.canShow(in: window, setup: setup))
        #expect(!MultipleExportWindow.canShow(in: window, format: .flac, setup: setup))
        #expect(document.fileURL == nil && !document.isDocumentEdited)
    }
}
