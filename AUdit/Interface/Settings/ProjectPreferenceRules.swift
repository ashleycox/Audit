import Foundation

/// Scalar rules follow the ranges and raw identifiers of the controls. Keep
/// generated families here so a new signal, effect or navigation unit acquires
/// exactly the same validation as the original set.
extension ProjectPreferenceSchema {
    @MainActor enum Rule {
        case flag
        case number(ClosedRange<Double>, integer: Bool = false)
        case numbers(Set<Double>)
        case choices(Set<String>)
        case string((String) -> Bool)
        case data((Data) -> Bool)
        case parameters(EffectDefinition)
        case presets(EffectDefinition)

        static func integers(_ range: ClosedRange<Int>) -> Self {
            .number(Double(range.lowerBound)...Double(range.upperBound), integer: true)
        }

        static func oneOf(_ values: [Int]) -> Self { .numbers(Set(values.map(Double.init))) }

        static func cases<T>(_ type: T.Type) -> Self where T: CaseIterable & RawRepresentable, T.RawValue == String {
            .choices(Set(type.allCases.map(\.rawValue)))
        }

        func accepts(_ value: Any) -> Bool {
            switch self {
            case .flag, .number, .numbers:
                guard let number = value as? NSNumber else { return false }
                let flag = CFGetTypeID(number) == CFBooleanGetTypeID()
                if case .flag = self { return flag }
                let raw = number.doubleValue
                guard !flag, raw.isFinite else { return false }
                if case .numbers(let choices) = self { return choices.contains(raw) }
                guard case .number(let range, let integer) = self, range.contains(raw) else { return false }
                return !integer || Int(exactly: raw) != nil
            case .choices(let choices): return (value as? String).map(choices.contains) == true
            case .string(let validate):
                guard let text = value as? String, !text.utf8.contains(0) else { return false }
                return validate(text)
            case .data(let validate): return (value as? Data).map(validate) == true
            case .parameters(let effect):
                return Self.validParameters(value, for: effect)
            case .presets(let effect):
                guard let sets = value as? [String: Any] else { return false }
                return sets.allSatisfy { Self.name($0.key) && Self.validParameters($0.value, for: effect) }
            }
        }

        static func name(_ name: String) -> Bool {
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                name.rangeOfCharacter(from: .controlCharacters) == nil
        }

        /// Choice fields are stored by their identifiers. The generator
        /// stores locale-independent text even for numeric controls.
        static func generator(_ parameter: SignalGeneratorParameter) -> Self {
            if let choices = parameter.choices { return .choices(Set(choices)) }
            return .string { raw in
                switch parameter {
                case .harmonics:
                    guard let partials = ToneGenerator.Harmonic.parse(raw) else { return false }
                    let sum = partials.reduce(0) { $0 + abs($1.weight) }
                    return sum.isFinite && sum > 0
                case .spectrum:
                    guard let points = NoiseGenerator.parseSpectrum(raw) else { return false }
                    return points.allSatisfy { $0.x > 0 && $0.x <= Double(UInt32.max) / 2 && (-100...30).contains($0.y) }
                        && zip(points, points.dropFirst()).allSatisfy { $0.x < $1.x }
                case .seed: return raw.isEmpty || UInt64(raw) != nil
                default: break
                }
                if parameter == .highCut && raw.isEmpty { return true }
                guard let value = Double(raw), value.isFinite else { return false }
                switch parameter {
                case .duration: return value > 0 && value <= 86_400
                case .frequency, .endFrequency: return value > 0 && value < Double(UInt32.max) / 2
                case .lowCut: return value >= 0 && value < Double(UInt32.max) / 2
                case .highCut: return value > 0 && value <= Double(UInt32.max) / 2
                case .pulseWidth: return value > 0 && value < 100
                case .level: return (-180...0).contains(value)
                case .phase, .relativePhase: return true
                default: return false
                }
            }
        }
    }

    static var scalarRules: [String: Rule] {
        let line = Rule.string { $0.rangeOfCharacter(from: .controlCharacters) == nil }
        let role = Rule.string { $0.isEmpty || UUID(uuidString: $0) != nil }
        let colours = Set(WaveColour.allCases.map(\.rawValue))
        var rules: [String: Rule] = [
            "initialEditorFocus": .choices(["editor", "first"]),
            "sample.jump": .number(Double.leastNonzeroMagnitude...Double.greatestFiniteMagnitude),
            "sample.length": .integers(1...8192),
            "sample.context": .numbers(Set(SampleRepairDefaults.durations)),
            "sample.span": .oneOf(SampleRepairDefaults.spans),
            "previewRangeUnits": .choices(["frames", "seconds"]),
            "snapSearchMS": .number(0.1...100),
            "snapReference": .integers(0...32),
            "snap.gridMS": .number(0.01...60_000),
            "snap.priority": .cases(EditSnap.Priority.self),
            "pointer.zoomAnchor": .cases(PointerPolicy.Anchor.self),
            "pointer.selectedDrag": .cases(PointerPolicy.Drag.self),
            "fade.clipboardOverlap": .number(0...3_600),
            "fade.bracketOverlap": .number(0.000001...3_600),
            "fade.timelineOverlap": .number(0.000001...3_600),
            "fade.in": .number(0...3_600),
            "fade.out": .number(0...3_600),
            PreviewMeasurements.joinKey: .number(-80...0),
            "pausedWindMode": .cases(PausedWindMode.self),
            "rewindSpeed": .number(0.125...16),
            "fastForwardSpeed": .number(0.125...16),
            "transport.stopRule": .cases(PlaybackRules.Stop.self),
            "transport.selectionEnd": .cases(PlaybackRules.End.self),
            "transport.passPause": .number(0...60),
            "scrub.mode": .cases(ScrubGesture.Mode.self),
            "scrub.duration": .number(0.01...2),
            "scrub.gain": .number(-60...0),
            "scrub.limit": .number(0.25...4),
            "transportLayout": .choices(["bottom", "side", "hidden"]),
            "waveformColour": .choices(colours),
            "selectionColour": .choices(colours),
            "markerColour": .choices(colours),
            "finishMarkerColour": .choices(colours.union(["same"])),
            "markerWidth": .integers(1...4),
            "channelArrangement": .choices(["stacked", "overlay"]),
            "rulerUnits": .choices(["time", "seconds", "frames", "timecode"]),
            "amplitudeRuler": .choices(["hidden", "linear", "db"]),
            "followPlayhead": .cases(FollowPlayhead.self),
            "overviewHeight": .numbers([0, 22, 36, 48, 64, 96]),
            "ruler.secondary": .choices(["off", "time", "seconds", "frames", "timecode"]),
            "ruler.origin": .cases(RulerOrigin.self),
            "ruler.secondOrigin": .cases(RulerOrigin.self),
            "ruler.rate": .choices(Set(ProgrammeTimecode.Rate.allCases.map(\.rawValue)).union(["Document"])),
            "spectrum.fft": .oneOf([0] + SpectrogramOptions.sizes),
            "spectrum.overlap": .numbers(Set(SpectrogramOptions.overlaps).union([-1])),
            "spectrum.window": .cases(SpectrogramOptions.Window.self),
            "spectrum.palette": .cases(SpectrogramOptions.Palette.self),
            "spectrum.low": .number(0...384_000),
            "spectrum.high": .number(0...384_000),
            "spectrum.floor": .number(-160...0),
            "spectrum.range": .number(1...180),
            EditorDisplay.Key.textSize: .cases(EditorDisplay.TextSize.self),
            EditorDisplay.Key.transportLabels: .cases(EditorDisplay.TransportLabels.self),
            EditStatusWindow.unitsKey: .choices(["time", "frames"]),
            "spokenTimeUnits": .choices(["seconds", "frames"]),
            "spokenPrecision": .integers(0...6),
            "spokenFieldOrder": .string { text in
                let names = text.components(separatedBy: ",")
                return names.count == Set(names).count && names.allSatisfy { SpokenField(rawValue: $0) != nil }
            },
            "heldSeekSeconds": .numbers([0, 0.25, 0.5, 1, 2]),
            "spokenMeterSeconds": .numbers([0.5, 1, 3, 5, 10]),
            "clippingRepeatSeconds": .numbers([0, 1, 3, 5, 10, 30]),
            "waveActivityDB": .numbers([-96, -80, -72, -60, -48, -36, -24]),
            "timing.channel": .integers(1...32),
            "timing.frequency": .number(SpeedMeasurement.referenceRange),
            "timing.interval": .number(0.1...600),
            "timing.search": .number(0.001...30),
            "timing.confidence": .number(0...1),
            "analysis.leadIn": .number(0...10),
            "analysis.leadOut": .number(0...10),
            "analysis.soundProcessor": .cases(SoundFeatureProcessor.self),
            "analysis.soundSimilarity": .number(0...1),
            "analysis.topicSimilarity": .number(0...1),
            "analysis.takeWords": .integers(2...8),
            "analysis.resultLimit": .integers(1...200),
            "analysis.loudnessWindow": .number(0.05...10),
            "analysis.dropoutMinimumMS": .number(1...500),
            "analysis.overloadMinimumFrames": .integers(1...128),
            "analysis.transitionDecibels": .number(1...60),
            "analysis.imbalanceDecibels": .number(1...60),
            SpeechAnalysisPreferences.Key.roomTone: .number(-90...0),
            SpeechAnalysisPreferences.Key.language: line,
            SpeechAnalysisPreferences.Key.target: line,
            SpeechAnalysisPreferences.Key.sensitivity: .choices(["Low", "Medium", "High"]),
            SpeechAnalysisPreferences.Key.confidence: .number(0...1),
            "analysis.target": .number(-60...0),
            "analysis.tolerance": .number(0...20),
            "analysis.stage": .cases(AnalysisRecipe.Stage.self),
            "analysis.channels": .cases(AnalysisRecipe.Channels.self),
            "analysis.order": .cases(AnalysisRecipe.Order.self),
            SavedAnalysisRecipe.selectedKey: line,
            "caption.lines": .integers(1...12),
            "caption.characters": .integers(1...240),
            "caption.speed": .number(1...100),
            "caption.minimum": .number(0...60),
            "caption.maximum": .number(0.1...600),
            "caption.gap": .number(0...10),
            "caption.clock": .cases(CaptionDelivery.Clock.self),
            "caption.format": .cases(CaptionFile.Format.self),
            "playbackDevice": line, "monitorDevice": line,
            "playbackRole": role, "monitorRole": role,
            "playbackPair": .integers(0...Int(UInt16.max)),
            "monitorPair": .integers(0...Int(UInt16.max)),
            PlaybackChannelMode.key: .oneOf(PlaybackChannelMode.allCases.map(\.rawValue)),
            "outputBufferFrames": .numbers([0, 32, 64, 128, 256, 512, 1024, 2048]),
            InputCalibration.offsetKey: .integers(-768_000...768_000),
            "recordCountIn": .integers(0...16),
            "recordTempo": .integers(20...300),
            "recordPreRoll": .number(0...30),
            "takeName": line, "takePattern": line,
            "takeSplitRule": .cases(TakeFilePolicy.Rule.self),
            "takeSplitSeconds": .integers(1...604_800),
            "takeSplitMB": .integers(1...1_000_000),
            "minimumRecordingSpaceMB": .integers(0...1_000_000),
            "recoveryDelay": .integers(5...3600),
            "effectPreviewPosition": .choices(["start", "end", "playhead"]),
            "pluginEditor": .choices(["vendor", "parameters"]),
            "compare.basis": .cases(ComparisonOptions.Basis.self),
            "compare.tail": .cases(ComparisonOptions.Tail.self),
            "generator.speech.voice": line,
            "generator.speech.language": line,
            "generator.speech.intendedName": line,
            "generator.speech.rate": .number(SpeechGeneratorOptions.rateRange),
            "generator.speech.pitch": .number(SpeechGeneratorOptions.pitchRange),
            "generator.speech.volume": .number(SpeechGeneratorOptions.volumeRange),
            "generator.speech.intonation": .cases(SpeechIntonation.self),
            "generator.speech.punctuation": .cases(SpeechPunctuationMode.self),
            SpeechPreviewLength.key: .integers(1...Int.max),
            TimelineBrowserState.filterKey: .cases(TimelineBrowserFilter.self),
            TimelineBrowserState.orderKey: .cases(TimelineBrowserOrder.self),
            TimelineBrowserState.timeKey: .cases(TimelineBrowserTime.self),
            TimelineBrowserState.cueSecondsKey: .integers(1...30),
            "newTrack.prefix": line,
            "newTrack.format": .choices([TrackFormat.mono.rawValue, TrackFormat.stereo.rawValue]),
            "newTrack.height": .oneOf([0] + Array(stride(from: 64, through: 280, by: 12))),
            "newTrack.interpolation": .cases(MixEnvelope.Ramp.self),
            "newClip.overlap": .cases(ClipOverlap.self),
            "exchange.format": .cases(ProjectInterchange.Format.self),
            "exchange.render": .cases(ProjectInterchange.Render.self),
            "exchange.handles": .number(0...(1e14 / 768_000)),
            "exchange.rate": .oneOf([0] + ProjectInterchange.rates),
            "exportPathPattern": line,
            CommandHistory.projectKey: .string { value in
                value.components(separatedBy: ",").allSatisfy { EditorCommand(rawValue: $0) != nil }
            }
        ]
        for key in ["markerPreviewSeconds", "cutPreviewBefore", "cutPreviewAfter", "openingZoomSeconds", "effectPreviewSeconds"] {
            rules[key] = .number(0.001...3_600)
        }
        for key in ["guide.playhead", "guide.preview", "guide.grid"] { rules[key] = .cases(GuidePattern.self) }
        for signal in MeterProfile.Signal.allCases {
            rules[signal.key("meterStyle")] = .cases(MeterProfile.Style.self)
            rules[signal.key("meterFloor")] = .oneOf(MeterProfile.floors)
            rules[signal.key("meterHoldSeconds")] = .oneOf(MeterProfile.durations)
            rules[signal.key("meterReference")] = .oneOf(MeterProfile.references)
            rules[signal.key("meterAverageMS")] = .oneOf(MeterProfile.averages)
            rules[signal.key("meterClipReset")] = .cases(MeterProfile.ClipReset.self)
        }
        for target in SnapControl.allCases { rules[target.key + ".radius"] = .number(1...40) }
        for family in PostEditFamily.allCases { rules[family.key] = .cases(PostEditFamily.Rule.self) }
        for tool in DetectionTool.allCases {
            rules[tool.key("channels")] = .cases(DetectionOptions.Channels.self)
            rules[tool.key("channel")] = .integers(1...32)
            rules[tool.key("threshold")] = .number(tool.thresholdRange)
            rules[tool.key("minimum")] = .number(tool.minimumRange)
            rules[tool.key("hysteresis")] = .number(0...60)
            for key in ["gap", "leading", "trailing"] { rules[tool.key(key)] = .number(0...3_600) }
        }
        for tool in AuditionContext.Tool.allCases {
            rules[tool.key("source")] = .cases(AuditionContext.Source.self)
            rules[tool.key("in")] = .number(0...3_600)
            rules[tool.key("out")] = .number(0...3_600)
            rules[tool.key("pause")] = .number(0...60)
        }
        for use in RecordingWarningOptions.Use.allCases {
            rules[use.key(RecordingWarningOptions.thresholdKey)] = .number(-100 ... -20)
            rules[use.key(RecordingWarningOptions.delayKey)] = .number(0.25...30)
            rules[use.key(RecordingWarningOptions.dropoutKey)] = .number(1...500)
        }
        for kind: SignalGeneratorKind in [.tone, .noise, .silence] {
            for parameter in kind.parameters { rules[parameter.key(in: kind)] = .generator(parameter) }
        }
        for distance: NavigationDistance in [.seek, .skip, .fineEdge, .coarseEdge] {
            rules[distance.unitKey] = .choices(Set(distance.units.map(\.rawValue)))
            for unit in distance.units { rules[distance.key(unit)] = .number(unit.limits, integer: unit == .frames) }
        }
        for command in [EditorCommand.playOne, .playTwo, .playThree] {
            rules[command.rawValue + "Region"] = .cases(PlaybackRegion.self)
            rules[command.rawValue + "Repeats"] = .integers(0...999)
        }
        return rules
    }
}
