import AppKit
import SwiftUI
import Testing
@testable import AUdit

struct RecordingQualityTests {
    private var settings: QualityAnalysisSettings { .init(defaults: UserDefaults(suiteName: UUID().uuidString)!) }
    @Test func clippedRunUsesOriginalFramesAndSelectedChannel() async throws {
        let clip = try AudioClip(samples: [[1, 1, 1, 1, 1], [1, 0, -1, 1, 0]], sampleRate: 8_000)
        // Analyze a nonzero range on the right channel only while the left stays saturated. The expected
        // overload positions are document frame numbers, independent of the excerpt start.
        let result = try await RecordingQualityAnalysis.analyse(clip, range: 1..<5, channels: [1], settings: settings)
        let runs = result.findings.filter { $0.kind == .overload }
        #expect(runs.map(\.range) == [2..<4])
        #expect(runs.first?.channel == 1)
        #expect(result.envelope.first?.range == 1..<5)
    }

    @Test func positiveMaximumOfSixteenBitPCMIsAFullScaleSample() async throws {
        var clip = try AudioClip(samples: [[32766.0 / 32768, 32767.0 / 32768, 0]], sampleRate: 8_000)
        clip.sourceFormat = .init(fileExtension: "wav", formatID: 0, bits: 16, floatingPoint: false, metadata: [:], channelLayout: nil)
        let report = try await RecordingQualityAnalysis.analyse(clip, range: 0..<3, channels: [0], settings: settings)
        #expect(report.findings.filter { $0.kind == .overload }.map(\.range) == [1..<2])
    }

    @Test func briefInteriorZerosAreSeparateFromLeadingAndTrailingSilence() async throws {
        var values = [Float](repeating: 0, count: 16400)
        values[8079] = 0.5
        values[8201] = 0.5
        let audio = try AudioClip(samples: [values], sampleRate: 8_000)
        let report = try await RecordingQualityAnalysis.analyse(audio, range: 0..<audio.frameCount, channels: [0], settings: settings)
        #expect(report.findings.filter { $0.kind == .dropout }.map(\.range) == [8080..<8201])
    }

    @Test func longQuietRangeIncludesItsFinalFrameAndHasNoCandidateRoomToneForDigitalSilence() async throws {
        let audio = try AudioClip.silence(frames: 17001, sampleRate: 8_000, channels: 1)
        let report = try await RecordingQualityAnalysis.analyse(audio, range: 41..<17001, channels: [0], settings: settings)
        #expect(report.findings.filter { $0.kind == .pause }.map(\.range) == [41..<17001])
        #expect(!report.findings.contains { $0.kind == .roomTone })
    }

    @Test func quietNonzeroAudioHasARoomToneCandidateAndALevelTransition() async throws {
        let quiet = [Float](repeating: 0.001, count: 4_000)
        let audio = try AudioClip(samples: [quiet + [Float](repeating: 0.125, count: 800)], sampleRate: 8000)
        let report = try await RecordingQualityAnalysis.analyse(audio, range: 0..<4800, channels: [0], settings: settings)
        #expect(report.findings.first { $0.kind == .roomTone }?.range == 0..<4000)
        #expect(report.findings.first { $0.kind == .levelChange }?.range == 4000..<4800)
    }

    @Test func intermittentOneSidedAudioLocatesTheAffectedPassage() async throws {
        let both = [Float](repeating: 0.125, count: 800)
        let audio = try AudioClip(samples: [[Float](repeating: 0.125, count: 5600),
                                           both + [Float](repeating: 0, count: 4000) + both], sampleRate: 8000)
        let report = try await RecordingQualityAnalysis.analyse(audio, range: 0..<5600, channels: [0, 1], settings: settings)
        #expect(report.findings.first { $0.title == "Sustained channel imbalance" }?.range == 800..<4800)
    }

    @Test func customisedThresholdsExcludeShortOverloadsDropoutsAndRoomLevelAudio() async throws {
        let domain = UUID().uuidString, defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(3, forKey: "analysis.overloadMinimumFrames")
        defaults.set(50.0, forKey: "analysis.dropoutMinimumMS")
        defaults.set(-80.0, forKey: "analysis.quietLevelDB")
        defaults.set(0.2, forKey: "analysis.pauseSeconds")
        var samples = [Float](repeating: 0.001, count: 3600)
        samples[0] = 1; samples[1] = 1
        samples[799] = 0.5; samples[881] = 0.5
        for i in 800..<881 { samples[i] = 0 }
        let clip = try AudioClip(samples: [samples], sampleRate: 8000)
        let report = try await RecordingQualityAnalysis.analyse(clip, range: 0..<3600, channels: [0], settings: .init(defaults: defaults))
        #expect(!report.findings.contains { [.overload, .dropout, .pause].contains($0.kind) })
    }

    @Test func speechOverlayDistinguishesDropoutsFromGapsWithoutChangingTheirTiming() {
        let findings = [
            AnalysisFinding(kind: .dropout, range: 7..<10, title: "Possible dropout"),
            AnalysisFinding(kind: .dropout, range: 13..<17, title: "Possible dropout"),
            AnalysisFinding(kind: .pause, range: 25..<45, title: "Quiet passage")
        ]
        let report = RecordingQualityReport(summary: "Levels", findings: findings, envelope: [], sampleRate: 8000)
        let speech = [AnalysisFinding(kind: .word, range: 0..<9, title: "Audio"),
                      AnalysisFinding(kind: .transcript, range: 0..<25, title: "Audio sample")]
        let updated = report.correlatingSpeech(with: speech)
        #expect(updated.findings.map(\.id) == findings.map(\.id))
        #expect(updated.findings.map(\.range) == findings.map(\.range))
        #expect(updated.findings.map(\.title) == ["Possible microphone dropout during speech", "Possible dropout within a caption",
                                                  "Quiet passage outside marked speech"])
    }

    @Test func equalAndOppositeChannelsKeepTheirIndependentLevelsAndFlagMonoCancellation() async throws {
        let a: [Float] = [0.8, -0.8, 0.8, -0.8]
        // Invert one channel and reduce its amplitude. This gives the analyser an opposing-phase pair and an
        // independent level imbalance to report from the same frames.
        let audio = try AudioClip(samples: [a, a.map { -$0 / 4 }], sampleRate: 8_000)
        let report = try await RecordingQualityAnalysis.analyse(audio, range: 0..<4, channels: [0, 1], settings: settings)
        #expect(report.findings.contains { $0.kind == .imbalance && $0.title == "Opposing channels" })
        #expect(report.findings.contains { $0.kind == .imbalance && $0.channel == 0 })
    }

    @Test func centreFrequencyReadsTheToneInItsExplicitWindowAndIgnoresDC() async throws {
        let step = 2.0 * Double.pi * 1000.0 / 8000.0
        let signal: [Float] = (0..<4096).map { i in Float(0.45 + 0.25 * sin(step * Double(i))) }
        let audio = try AudioClip(samples: [signal], sampleRate: 8000)
        let report = try await RecordingQualityAnalysis.analyse(audio, range: 512..<3584, channels: [0], settings: settings, channelLabels: [1])
        let finding = try #require(report.findings.first { $0.title == "Centre-window frequency" })
        #expect(finding.range == 1024..<3072 && finding.channel == 1)
        #expect(finding.detail.contains(1000.0.formatted(.number.precision(.fractionLength(1))) + " Hz"))
    }

    @Test func dialogueFocusReducesSideAudioByNineDecibelsRelativeToTheSameCentreSignal() async throws {
        let tone = (0..<1600).map { Float(0.2 * sin(2 * Double.pi * 600 * Double($0) / 16000)) }
        let centre = try AudioClip(samples: [tone, tone], sampleRate: 16000)
        let side = try AudioClip(samples: [tone, tone.map { -$0 }], sampleRate: 16000)
        let focusCentre = try await DialogueFocus.preview(centre)
        let focusSide = try await DialogueFocus.preview(side)
        let a = focusCentre.interleaved(100..<101), b = focusSide.interleaved(100..<101)
        #expect(abs(a[0] * pow(10, -9.0 / 20) - b[0]) < 1e-10)
        #expect(abs(b[1] + b[0]) < 1e-10)
        #expect(focusSide.frameCount == side.frameCount && focusSide.sampleRate == side.sampleRate)
        #expect(side.samples(channel: 0, in: 0..<tone.count) == tone)
    }

    @Test func fadeRunsAreLocalisedBetweenSteadyPassages() async throws {
        let rate = 8000
        let levels = [Float](repeating: 0.02, count: rate) +
            (0..<rate).map { Float(0.02 + 0.48 * Double($0) / Double(rate - 1)) } +
            [Float](repeating: 0.5, count: rate)
        let audio = try AudioClip(samples: [levels + levels.reversed()], sampleRate: Double(rate))
        let report = try await RecordingQualityAnalysis.analyse(audio, range: 0..<audio.frameCount, channels: [0], settings: settings)
        let attack = try #require(report.findings.first { $0.title == "Possible fade in" })
        let release = try #require(report.findings.first { $0.title == "Possible fade out" })
        #expect(abs(attack.range.lowerBound - rate) <= rate / 10)
        #expect(abs(attack.range.upperBound - 2 * rate) <= rate / 10)
        #expect(abs(release.range.lowerBound - 4 * rate) <= rate / 10)
        #expect(abs(release.range.upperBound - 5 * rate) <= rate / 10)
        #expect(report.summary.contains("Possible fade in from"))
    }

    @Test func measuredEQBandsUseTheSameAudioWindowAndTheRendererFilterHistory() async throws {
        let rate = 16000.0, step = 2 * Double.pi / rate
        let samples = (0..<24000).map { i in Float(0.1 * sin(1000 * step * Double(i)) + 0.08 * sin(3500 * step * Double(i))) }
        let clip = try AudioClip(samples: [[Float](repeating: 0, count: samples.count), samples], sampleRate: rate)
        let parameters: [String: Double] = ["frequency": 1000, "gain": 9, "q": 4]
        let selected = 299..<22371
        let measurement = try await EqualizerBandMeasurement.measure(clip, selection: selected, channel: 1,
                                                                      position: 75, effect: .parametric, settings: parameters)
        let expectedStart = selected.lowerBound + Int(Double(selected.count - 4096) * 0.75)
        #expect(measurement.frames == expectedStart..<(expectedStart + 4096))
        let mid = try #require(measurement.bands.first { $0.lowerHz == 500 }?.changeDB)
        let high = try #require(measurement.bands.first { $0.lowerHz == 2000 }?.changeDB)
        #expect(abs(mid - 9) < 0.01 && abs(high) < 0.2)
        let rendered = try CatalogEffect.parametric.render(clip.sliced(selected), values: parameters)
        let plain = try await SpectralProcessor.analyze(clip.sliced(measurement.frames), channel: 1, size: 4096, percent: 0)
        let localStart = expectedStart - selected.lowerBound
        let applied = try await SpectralProcessor.analyze(rendered.sliced(localStart..<(localStart + 4096)), channel: 1, size: 4096, percent: 0)
        let bins = plain.levels.indices.filter { (500..<2000).contains(Double($0) * plain.binWidth) }
        let reference = 10 * log10(bins.reduce(0) { $0 + pow(10, applied.levels[$1] / 10) } / bins.reduce(0) { $0 + pow(10, plain.levels[$1] / 10) })
        #expect(abs(mid - reference) < 1e-9)
        #expect(measurement.bands.first?.changeDB == nil)
    }

    @Test func equalizerResponseReadsTheSamePeakGainUsedByTheFilter() throws {
        let parameters = EffectDefinition.catalog(.parametric).defaults(channels: 1).merging(["frequency": 1000, "gain": 6]) { _, value in value }
        let stages = try FilterEffects.equalizerStages(rate: 48_000, effect: .parametric, settings: parameters)
        let filter = try #require(stages.first)
        #expect(abs(20 * log10(filter.magnitude(at: 2 * .pi * 1000 / 48_000)) - 6) < 1e-8)
    }

    @Test func linearAndLogarithmicFadeReadoutsMatchRenderedSamples() throws {
        let input = try AudioClip(samples: [[1, 1, 1, 1, 1]], sampleRate: 48_000)
        for logarithmic in [true, false] {
            let curve = AudioEffects.FadeCurve(fromDB: -160, toDB: 3, logarithmic: logarithmic)
            let result = try AudioEffects.fade(input, fromDB: -160, toDB: 3, logarithmic: logarithmic)
            #expect(result.interleaved(0..<5) == (0..<5).map { curve.amplitude(at: Double($0) / 4) })
        }
    }
}

@MainActor struct PluginDisplayReadingTests {
    @Test func recognisesRenderedVendorTextWithoutAnAccessibilityLabel() async throws {
        let fixture = OCRFixture(frame: NSRect(x: 0, y: 0, width: 480, height: 100))
        let panel = NSPanel(contentRect: fixture.bounds, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        defer { panel.close() }
        panel.isReleasedWhenClosed = false
        panel.contentView = fixture
        #expect(!AUPluginDisplayReader.canRead(panel))
        panel.title = "Vendor Editor"
        AUPluginDisplayReader.install(in: panel)
        try captureQualityWindow(panel, name: "vendor-reader", appearance: .aqua, includesTitlebar: true)
        #expect(AUPluginDisplayReader.canRead(panel))
        let (lines, error): ([String], String?) = await withCheckedContinuation { signal in
            AUPluginDisplayReader.recogniseText(in: fixture) { lines, error in signal.resume(returning: (lines, error)) }
        }
        #expect(error == nil)
        #expect(lines.joined(separator: " ").contains("OUTPUT GAIN"))
    }

    @Test func recognisedLinesRemainSelectableInAKeyboardAccessibleTextView() throws {
        let lines = (1...25).map { "Band \($0), gain 0.0 dB" }
        let alert = AUPluginDisplayReader.result(lines: lines, error: nil)
        let text = try #require((alert.accessoryView as? NSScrollView)?.documentView as? NSTextView)
        #expect(text.isSelectable && !text.isEditable && text.string == lines.joined(separator: "\n"))
        #expect(text === alert.window.initialFirstResponder && AUPluginDisplayReader.isDisplaySheet(alert.window))
        #expect(InterfaceShortcuts().controls(in: alert.window).contains { $0.target.title.hasSuffix("Close — Activate") })
        try captureQualityWindow(alert.window, name: "recognised-text", appearance: .aqua)
    }

    private final class OCRFixture: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor.white.setFill()
            dirtyRect.fill()
            ("OUTPUT GAIN" as NSString).draw(at: .init(x: 20, y: 28), withAttributes: [
                .font: NSFont.systemFont(ofSize: 32, weight: .medium), .foregroundColor: NSColor.black
            ])
        }
    }
}

extension RecordingQualityTests {
    @Test func pauseRulesUseIndividualRMSLevelsAndRespectAnalysisBounds() async throws {
        let domain = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let settings = DetectionOptions(threshold: -40, minimum: 0.2, leading: 0.2, trailing: 0.05, channels: .one)
        DetectionTool.pauses.store(settings, in: defaults)
        var left = [Float](repeating: 0.5, count: 500)
        left.replaceSubrange(100..<300, with: repeatElement(0, count: 200))
        let input = try AudioClip(samples: [left, Array(repeating: 0.25, count: 500)], sampleRate: 1_000)
        let report = try await RecordingQualityAnalysis.analyse(input, range: 0..<500, channels: [0, 1], settings: .init(defaults: defaults))
        #expect(report.pauseCount == 1)
        #expect(report.findings.first { $0.kind == .pause }?.range == 0..<350)
    }
}
