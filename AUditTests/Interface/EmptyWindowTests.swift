import AppKit
import SwiftUI
import Testing
@testable import AUdit

@MainActor struct EmptyWindowTests {
    /// Walk the actual offscreen control tree, including SwiftUI's virtual
    /// children. Retain visited objects to avoid reusing an identity.
    private func element(_ id: String, in root: AnyObject) -> AnyObject? {
        var found = [ObjectIdentifier: AnyObject]()
        var queue = [root]
        while let item = queue.popLast() {
            let key = ObjectIdentifier(item)
            guard found[key] == nil else { continue }
            found[key] = item
            if AUditControlString(item, "AXIdentifier") == id { return item }
            queue.append(contentsOf: AUditControlChildren(item).map { $0 as AnyObject })
        }
        return nil
    }

    private func emptySound(_ defaults: UserDefaults) -> SoundDocument {
        let document = SoundDocument()
        document.warningDefaults = defaults
        document.makeWaveformEditor = { clip, _ in
            let speech = EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in })
            return EditorSession(clip: clip, displayName: "audit-demo.wav", speech: speech, defaults: defaults)
        }
        document.makeWindowControllers()
        return document
    }

    @Test func emptySoundDescribesTheInputChooserAndOffersTracks() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let document = emptySound(defaults)
        defer { document.close() }
        let session = try #require(document.session)
        let window = try #require(document.windowControllers.first?.window)
        let content = try #require(window.contentView)
        for (width, height, appearance) in [(420, 320, NSAppearance.Name.aqua), (940, 620, .darkAqua),
                                            (1440, 900, .accessibilityHighContrastAqua)] {
            window.setContentSize(.init(width: width, height: height))
            window.appearance = NSAppearance(named: appearance)
            content.layoutSubtreeIfNeeded()
            await Task.yield()
            content.layoutSubtreeIfNeeded()
            let group = try #require(element("editor.emptyActions", in: content))
            let button = try #require(element("emptyEditor.record", in: group))
            let hint = AUditControlString(button, "AXHelp")
            #expect(hint.contains("Choose an input before recording."))
            #expect(!hint.localizedCaseInsensitiveContains("finish"))
            #expect(element("emptyEditor.addTrack", in: group) != nil)
            #expect(element("selectionReadout", in: content) == nil)
            try captureQualityWindow(window, name: "sound-start-\(width)", appearance: appearance)
        }
        #expect(!window.isVisible)
        #expect(session.clip.frameCount == 0)
    }

    @Test(arguments: [EditorCommand.addMonoTrack, .addStereoTrack])
    func addingTheFirstTrackKeepsTheWindowAndSampleRate(_ command: EditorCommand) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let document = emptySound(defaults)
        defer { document.close() }
        let window = try #require(document.windowControllers.first?.window)
        let editor = try #require(document.session)
        let actions = EmptyEditorActions.Context.waveform(editor)
        #expect(actions.canPerform(command))
        actions.perform(command)
        let timeline = try #require(document.timelineSession)
        #expect(timeline.project.tracks.count == 1)
        #expect(timeline.project.tracks.first?.format == (command == .addMonoTrack ? .mono : .stereo))
        #expect(timeline.project.sampleRate == editor.clip.sampleRate)
        #expect(document.windowControllers.first?.window === window)
        // The old sound can no longer add tracks through a stale menu.
        #expect(!actions.canPerform(command))
        #expect(!window.isVisible)
    }
}
