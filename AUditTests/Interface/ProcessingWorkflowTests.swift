import AppKit
import Observation
import SwiftUI
import Testing
@testable import AUdit

extension DocumentWorkflowTests {
    /// Exercise both previews before committing. In particular the attenuated
    /// preview must never become the replacement or change the other channel.
    @Test func findPreviewAndRepairAClippedPeakThenUndo() async throws {
        var left = [Float](repeating: 0.125, count: 8_000)
        left.replaceSubrange(100..<107, with: [0.35, 0.82, 1, 1, 1, 0.82, 0.35])
        let audio = try AudioClip(samples: [left, [Float](repeating: -0.25, count: left.count)], sampleRate: 8_000)
        let sound = try Sound(audio: audio)
        defer { sound.close() }
        let original = sound.editor.clip
        let player = SilentPlayback()
        let model = AnalysisWorkspace(document: sound.document, defaults: sound.defaults, transport: player)
        defer { model.cancel(); model.stopPreview() }
        model.run(.quality)
        await model.waitForOperation()
        let peak = try #require(model.results.rows.first { $0.kind == .overload })
        try #require(model.canRepairClipping(peak))
        model.prepareClippingRepair(peak)
        await model.waitForOperation()
        let repair = try #require(model.clippingRepair)
        #expect(repair.target.range == 102..<105)
        let view = AnalysisClippingRepairView(model: model, repair: repair).defaultAppStorage(sound.defaults)
        let panel = NSPanel(contentViewController: ShortcutSurface.hosting(view))
        panel.isReleasedWhenClosed = false
        panel.title = AnalysisClippingRepairView.scope
        defer { panel.close() }
        await Self.layout(panel)
        try await Self.activate("clippingRepair.original", in: panel)
        #expect(player.isRunning && player.clip.sampleIdentity == repair.original.sampleIdentity)
        try await Self.activate("clippingRepair.preview", in: panel)
        #expect(player.isRunning && player.clip.sampleIdentity == repair.repaired.sampleIdentity)
        #expect(sound.editor.clip.sampleIdentity == original.sampleIdentity && !sound.document.isDocumentEdited)
        sound.editor.select(25..<300)
        let apply = try Self.control("clippingRepair.apply", in: panel)
        try await edit(sound) { try #require(apply.enabled && apply.perform()) }
        #expect(!player.isRunning && model.clippingRepair == nil)
        let repaired = sound.editor.clip
        try #require(repaired.frameCount == left.count && repaired.channelCount == 2)
        #expect(repaired.samples(channel: 0, in: 103..<104)[0] > 1.2)
        #expect(repaired.samples(channel: 1, in: left.indices) == original.samples(channel: 1, in: left.indices))
        for range in [0..<102, 105..<left.count] {
            #expect(repaired.samples(channel: 0, in: range) == original.samples(channel: 0, in: range))
        }
        #expect(sound.editor.selection == 25..<300 && sound.editor.canPerform(.undo))
        try sound.press("z", code: 6, flags: .command)
        #expect(sound.editor.clip.sampleIdentity == original.sampleIdentity)
        #expect(sound.window.firstResponder === sound.input && !panel.isVisible)
    }

    /// Drive the review rather than invoking the processor directly. Rehearsal
    /// should leave no files behind and a completed run must not be writable again.
    @Test func rehearseAndDeliverTwoBatchInputsWithoutEditingTheOpenSound() async throws {
        let sound = try Sound()
        defer { sound.close() }
        let other = sound.folder.appending(path: "answer.wav")
        try AudioFiles.write(AudioClip(samples: [sound.right], sampleRate: 48_000), to: other, encoding: .wave)
        let files = [sound.file, other]
        let originals = try files.map { try Data(contentsOf: $0) }
        let destination = sound.folder.appending(path: "Batch", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let review = BatchReview(inputs: files.map { QueuedAudio(url: $0) }, directory: destination,
                                 steps: [BatchStep(effect: .waveform(.invert))],
                                 settings: EncoderSettings(encoding: .wave), clipboard: nil)
        let run = BatchRun(review: review)
        let job = ToolWork()
        let form = BatchReviewView(run: run, job: job).defaultAppStorage(sound.defaults)
        let panel = NSWindow(contentViewController: ShortcutSurface.hosting(form))
        panel.title = BatchReviewView.scope
        panel.isReleasedWhenClosed = false
        defer { run.stop(); panel.close() }
        await Self.layout(panel)
        await run.task?.value
        try #require(run.ready == 2 && run.selected == review.items[0].id)
        try await Self.activate("batchReview.rehearse", in: panel)
        await run.task?.value
        #expect(run.current?.state == .rehearsed)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        try await Self.activate("batchReview.write", in: panel)
        await run.task?.value
        await Self.layout(panel)
        try #require(run.remaining == 0 && run.results().count == files.count)
        #expect(try !Self.control("batchReview.write", in: panel).enabled)
        #expect(try !Self.control("batchReview.rehearse", in: panel).enabled)
        for (index, item) in run.review.items.enumerated() {
            try #require(item.state == .written)
            let output = try #require(item.destination)
            let delivered = try AudioFiles.read(output)
            let input = try AudioFiles.read(files[index])
            try #require(delivered.frameCount == input.frameCount && delivered.channelCount == input.channelCount)
            #expect(delivered.sampleRate == input.sampleRate)
            let frames = 0..<input.frameCount
            #expect(delivered.interleaved(frames) == input.interleaved(frames).map { -$0 })
            #expect(try Data(contentsOf: files[index]) == originals[index])
        }
        #expect(!panel.isVisible && !sound.document.isDocumentEdited)
        #expect(sound.window.firstResponder === sound.input)
    }

    /// A stereo master needs the same gain on both channels. Verify that
    /// relationship in the delivered file as well as the working document.
    @Test func normaliseALinkedStereoMasterAndExportAListeningCopy() async throws {
        let left = (0..<8_000).map { Float(0.5 * sin(Double($0) * .pi / 4)) }
        let audio = try AudioClip(samples: [left, left.map { $0 / 2 }], sampleRate: 8_000)
        let sound = try Sound(audio: audio)
        defer { sound.close() }
        let original = try Data(contentsOf: sound.file)
        let editor = sound.editor
        let frames = left.indices
        editor.select(frames)
        try #require(editor.canPerform(.normalize))
        let effect = EffectDefinition.basic(.normalize)
        var dismissed = false
        let view = EffectEditor(effect: effect, editor: editor, named: nil) { dismissed = true }
        let panel = NSPanel(contentViewController: ShortcutSurface.hosting(view.defaultAppStorage(sound.defaults)))
        panel.isReleasedWhenClosed = false
        panel.title = effect.title
        defer { panel.close() }
        await Self.layout(panel)
        try await edit(sound) {
            try await Self.activate("Apply", in: panel)
            if editor.processing {
                await withCheckedContinuation { completion in
                    withObservationTracking { _ = editor.processing } onChange: { completion.resume() }
                }
            }
        }
        try #require(dismissed && sound.document.isDocumentEdited)
        #expect(editor.canPerform(.exportSound) && editor.selection == frames)
        let options = MultipleExportOptions(source: .waveform(editor.clip, frames, [0, 1]), name: "Master",
            initial: .sound, folder: sound.folder, defaults: sound.defaults, singleFile: true)
        defer { options.close() }
        options.selectFormat(.wave)
        await options.waitForReview()
        let output = sound.folder.appending(path: "Master.wav")
        try await ExportWriter.writeSingle(options.plan.get(), to: output)
        let result = try AudioFiles.read(output)
        try #require(result.frameCount == frames.count && result.channelCount == 2)
        #expect(result.sampleRate == 8_000)
        let target = Float(pow(10.0, -1.0 / 20.0))
        for clip in [editor.clip, result] {
            for channel in 0..<2 {
                let samples = clip.samples(channel: channel, in: frames)
                let gain = channel == 0 ? 2 * target : target
                let deviations = zip(samples, left).map { abs($0 - $1 * gain) }
                #expect((deviations.max() ?? .infinity) < 0.0001)
            }
        }
        #expect(sound.window.firstResponder === sound.input && !panel.isVisible)
        #expect(try Data(contentsOf: sound.file) == original)
    }
}
