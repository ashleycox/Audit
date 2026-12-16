import AppKit
import SwiftUI
import Testing
@testable import AUdit

struct RestorationSuiteTests {
    private static let tools: [CatalogEffect] = [.adaptiveDenoise, .humRemoval, .reduceReverb, .mouthClicks, .restoreGaps]

    @Test(arguments: tools)
    func preservesTimingAndRecombinesWithDifference(_ tool: CatalogEffect) throws {
        var source = (0..<24000).map { Float(0.25 * sin(Double($0) * 0.05)) }
        source[8192] = 1
        for i in 16000..<16008 { source[i] = 0 }
        var clip = try AudioClip(samples: [source, source.map { -$0 }], sampleRate: 24000)
        clip.cueFrames = [300]
        let clean = try tool.render(clip, values: [:])
        let removed = try tool.render(clip, values: ["noiseOnly": 1])
        #expect(clean.frameCount == clip.frameCount && clean.cueFrames == [300] && clean.channelCount == 2)
        let range = 0..<clip.frameCount
        let a = clean.interleaved(range), b = removed.interleaved(range), c = clip.interleaved(range)
        #expect(c.indices.allSatisfy { abs(a[$0] + b[$0] - c[$0]) < 1e-10 })
        #expect(b.contains { abs($0) > 0.001 })
        #expect(throws: AudioEditError.self) { try tool.render(clip, values: ["restorationMix": -1]) }
    }

    @Test func suppressesMainsAndKeepsAnUnrelatedTone() throws {
        let signal = (0..<48000).map { i in Float(sin(Double(i) * Double.pi / 480) * 0.4) }
        let reference = (0..<48000).map { i in Float(cos(Double(i) * Double.pi / 24) * 0.4) }
        let audio = try AudioClip(samples: [signal, reference], sampleRate: 48000)
        let clean = try CatalogEffect.humRemoval.render(audio, values: [:])
        let tail = 40000..<48000
        #expect(clean.samples(channel: 0, in: tail).map(abs).max() ?? 1 < 0.002)
        #expect(clean.samples(channel: 1, in: tail).map(abs).max() ?? 0 > 0.38)
    }

    @Test func fillsShortDropoutAcrossBlocksAndPreservesLongPauses() throws {
        var input = [Float](repeating: 0.4, count: 18000)
        for i in 8190..<8195 { input[i] = 0 }
        for i in 12000..<14000 { input[i] = 0 }
        let audio = try AudioClip(samples: [input], sampleRate: 48000)
        let output = try CatalogEffect.restoreGaps.render(audio, values: [:])
        #expect(output.samples(channel: 0, in: 8190..<8195).allSatisfy { $0 > 0.35 })
        #expect(output.samples(channel: 0, in: 12000..<14000).allSatisfy { $0 == 0 })
    }

    @Test func estimatesBothPeakPolaritiesAndLeavesUncertainShouldersAlone() throws {
        let peak: [Float] = [0, 0.3, 0.9, 1, 1, 1, 0.9, 0.3, 0]
        let input = peak + peak.map { -$0 } + [0, 0, 1, 1, 1, 0, 0]
        let sound = try AudioClip(samples: [input], sampleRate: 48000)
        let repaired = try CatalogEffect.restoreGaps.render(sound, values: ["repairType": 2])
        let output = repaired.interleaved(0..<sound.frameCount)
        #expect(output[4] > 1 && output[4] < 2 && output[13] == -output[4])
        #expect(output[18...].elementsEqual(input[18...].map(Double.init)))
        let controls = EffectDefinition.catalog(.restoreGaps)
        #expect(!controls.visibleParameters(for: 1, values: ["repairType": 2]).contains { $0.id == "floorDB" })
        #expect(!controls.visibleParameters(for: 1, values: ["repairType": 1]).contains { $0.id == "peakDB" })
    }

    @Test func adaptsToANewNoiseLevelWithoutLosingTheAttack() throws {
        let input = (0..<48000).map { i in Float((i < 24000 ? 0.02 : 0.25) * sin(Double(i) * 0.18)) }
        let sound = try AudioClip(samples: [input], sampleRate: 24000)
        let clean = try CatalogEffect.adaptiveDenoise.render(sound, values: ["adapt": 0.15])
        let output = clean.interleaved(0..<sound.frameCount)
        #expect(output[20000..<23000].map(abs).max() ?? 1 < 0.01)
        #expect(output[24100..<24400].map(abs).max() ?? 0 > 0.16)
        #expect(output[44000..<47000].map(abs).max() ?? 1 < 0.12)
    }

    @Test func reducesLateReflectionsMoreThanTheDirectSound() throws {
        var input = [Float](repeating: 0, count: 12000)
        for i in 1800..<7000 {
            let envelope = exp(-Double(max(i - 3000, 0)) / 1200)
            input[i] = Float(0.5 * envelope * sin(Double(i) * 0.14))
        }
        let sound = try AudioClip(samples: [input], sampleRate: 24000)
        let clean = try CatalogEffect.reduceReverb.render(sound, values: [:])
        let output = clean.interleaved(0..<sound.frameCount)
        #expect(output[1900..<2100].map(abs).max() ?? 0 > 0.44)
        #expect(output[5200..<5800].map(abs).max() ?? 1 < 0.04)
    }

    @MainActor @Test func restorationWindowsExposeDifferencePlayback() throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let music = (0..<48000).map { i in Float(0.2 * sin(0.05 * Double(i) + 3 * sin(0.1 * Double(i)))) }
        let editor = EditorSession(clip: try AudioClip(samples: [music], sampleRate: 48000), displayName: "audit-demo.wav",
                                   speech: EditorSpeech(defaults: defaults, voiceOverEnabled: { false }, post: { _, _ in }),
                                   defaults: defaults, audio: SilentPlayback())
        defer { editor.close() }
        for tool in Self.tools {
            let definition = EffectDefinition.catalog(tool)
            let command = try #require(EditorCommand.command(for: definition))
            #expect(editor.canPerform(command))
            let view = EffectEditor(effect: definition, editor: editor, named: nil, audition: EffectAudition(player: SilentPlayback())) {}
            let panel = NSWindow(contentViewController: ShortcutSurface.hosting(view.defaultAppStorage(defaults)
                .background(Color(nsColor: .windowBackgroundColor))))
            panel.isReleasedWhenClosed = false
            defer { panel.close() }
            panel.setContentSize(NSSize(width: 550, height: 610))
            panel.contentView?.layoutSubtreeIfNeeded()
            let actions = InterfaceShortcuts().controls(in: panel)
            #expect(actions.contains { $0.target.title.contains("Play Difference") && $0.enabled })
            let prefix = "restoration-" + command.rawValue
            try captureQualityWindow(panel, name: prefix, appearance: .aqua)
            panel.setContentSize(NSSize(width: 620, height: 680))
            try captureQualityWindow(panel, name: prefix + "-dark", appearance: .darkAqua)
        }
    }
}
