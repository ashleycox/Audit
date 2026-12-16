import Foundation

enum DeliveryVerificationShortcuts {
    // Keep the suffixes stable across label changes. The registered action also distinguishes
    // controls that receive focus from buttons that activate.
    static let targets: Set<ShortcutTarget> = Set([
        ("cancelReplace", "Cancel Replacement", "Activate"),
        ("confirmReplace", "Replace Files", "Activate"),
        ("search", "Search outputs", "Focus"),
        ("failed", "Review Failed Only", "Activate"),
        ("all", "All Outputs", "Activate"),
        ("metadata", "Metadata Rules…", "Activate"),
        ("setups", "Export Setups…", "Activate"),
        ("useSetup", "Use Setup", "Activate"),
        ("deleteSetup", "Delete Setup…", "Activate"),
        ("setupName", "Setup name", "Focus"),
        ("setupVerification", "Verify files", "Activate"),
        ("saveSetup", "Save Setup", "Activate"),
        ("cancelSetup", "Cancel Change", "Activate"),
        ("confirmSetup", "Confirm Change", "Activate"),
        ("verify", "Verify Exported Files", "Activate"),
        ("editSpecification", "Delivery Specification…", "Activate"),
        ("sampleRate", "Required sample rate (Hz)", "Focus"),
        ("channels", "Required channel count", "Focus"),
        ("loudness", "Target integrated loudness (LUFS)", "Focus"),
        ("tolerance", "Loudness tolerance (LU)", "Focus"),
        ("peak", "Maximum true peak (dBTP)", "Focus"),
        ("resetSpecification", "Reset Specification", "Activate"),
        ("saveSpecification", "Save Specification", "Activate"),
        ("back", "Back to Options", "Activate"),
        ("results", "Verification Results", "Activate"),
        ("files", "Verified output files", "Focus"),
        ("play", "Play Flagged Passage", "Activate"),
        ("stop", "Stop Flagged Passage", "Activate"),
        ("source", "Go to Source Passage", "Activate")
    ].map { ShortcutTarget(kind: "control", context: "Export Audio", name: "export.delivery." + $0.0, action: $0.2, label: $0.1) })
        .union(basic)
        .union(advanced)
        .union(AudioEncoding.allCases.flatMap { encoder($0) })
        .union(ExportCorrection.allCases.map {
            ShortcutTarget(kind: "control", context: "Export Audio", name: "export.fix." + $0.field, action: "Activate", label: "Edit " + $0.rawValue)
        })
        .union(ExportMetadataPolicy.Field.allCases.flatMap { field in
            [ShortcutTarget(kind: "control", context: "Export Audio", name: "export.metadata." + field.rawValue,
                            action: "Activate", label: field.label),
             ShortcutTarget(kind: "control", context: "Export Audio", name: "export.answer." + field.rawValue,
                            action: "Activate", label: field.label + " for this export")]
        })
        .union([ShortcutTarget(kind: "control", context: "Export Audio", name: ExportSetup.key, action: "Activate", label: "Export setups")])
        .union([("deleteSetup", "Delete Setup…"), ("confirmSetup", "Confirm Change"), ("cancelSetup", "Cancel Change")].map {
            ShortcutTarget(kind: "control", context: "AUdit Settings", name: "export.delivery." + $0.0, action: "Activate", label: $0.1)
        })
}

/// Keep old IDs when folding output choices. Controls that are present on
/// both pages always dispatch directly to the current native control.
extension DeliveryVerificationShortcuts {
    private static func control(_ name: String, _ title: String, _ action: String = "Activate") -> ShortcutTarget {
        .init(kind: "control", context: "Export Audio", name: name, action: action, label: title)
    }

    static let basic: [ShortcutTarget] = [
        control("export.fileName", "File name", "Focus"), control("export.format", "Format"),
        control("export.advanced", "Advanced Options"), control("export.chooseFolder", "Choose output directory"),
        control("export.timeRange", "Range"), control("export.start", "Export"),
        control("export.reviewOutputs", "Review Outputs")
    ]

    static let advanced: [ShortcutTarget] = [
        control("export.scope", "Tracks"), control("export.singleFile", "Export One File As…"),
        control("export.padStems", "End all files at the project end frame"),
        control("export.eachCueInterval", "Export each consecutive marker interval"),
        control("export.startCue", "Starting marker"), control("export.endCue", "Ending marker"),
        control("export.nameTemplate", "Name template", "Focus"), control("export.conflicts", "Conflicting names"),
        control("sequence.chapters", "Review Chapters…"), control("export.codecPreview.source", "Preview source"),
        control("export.codecPreview.original", "Play Original"), control("export.codecPreview.encoded", "Play Encoded"),
        control("export.codecPreview.stop", "Stop Preview"), control("downmix.manual", "Assign input channels manually"),
        control("downmix.audition", "Audition downmix")
    ] + AudioEncoding.allCases.flatMap { codec in
        [control("export.edit." + codec.rawValue, "Edit " + codec.exportName + " settings"),
         control("export.include." + codec.rawValue, "Export " + codec.exportName)]
    }

    static func encoder(_ format: AudioEncoding) -> [ShortcutTarget] {
        EncoderOption.supported(by: format).map {
            control($0.id, $0.label, $0.id == "encoder.broadcastStart" ? "Focus" : "Activate")
        }
    }

    /// Offer only actions that could run in this draft. In particular, an
    /// unchecked encoder can be edited, but cannot supply a chapter file.
    @MainActor static func folded(in options: MultipleExportOptions, chapters: Bool) -> [ShortcutTarget] {
        var keys = targets.filter { target in
            switch target.controlName {
            case "export.delivery.verify", "export.delivery.setups", "export.delivery.metadata": true
            case "export.delivery.editSpecification": options.highlighted != nil
            default: false
            }
        }
        let plan = try? options.plan.get()
        let current = options.highlighted.flatMap { options.settings[$0] }
        let preview = options.highlighted.map(ExportCodecPreview.supports) == true
        let inputs: [Int]
        if case .waveform(let clip, _, let channels) = options.source, current?.channels == 2 {
            inputs = options.interval.time == .brackets ? channels : Array(0..<clip.channelCount)
        } else { inputs = [] }
        keys.formUnion(advanced.filter { item in
            if item.controlName?.hasPrefix("export.include.") == true { return !options.retrying }
            switch item.controlName {
            case "export.scope": if case .timeline = options.source { return !options.retrying }; return false
            case "export.singleFile": return !options.retrying && plan?.files.count == 1 && options.singleFileEncoderIssue == nil
            case "export.padStems": return !options.retrying && options.scope == .stems && options.interval.time == .entire
            case "export.eachCueInterval": return !options.retrying && options.interval.time == .cues
            case "export.startCue", "export.endCue":
                return !options.retrying && options.interval.time == .cues && !options.interval.eachInterval
            case "sequence.chapters": return chapters
            case "export.codecPreview.source": return preview && (plan?.items.count ?? 0) > 1
            case "export.codecPreview.original", "export.codecPreview.encoded": return preview && plan?.items.isEmpty == false
            case "export.codecPreview.stop": return preview && options.previewPlayback.mode?.isCodec == true
            case "downmix.manual", "downmix.audition": return inputs.count >= 2 && plan?.items.isEmpty == false
            default: return true
            }
        })
        if let current {
            keys.formUnion(encoder(current.encoding).filter { applicable($0.controlName, to: current) })
            if inputs.count >= 2, current.stereoRouting?.count == inputs.count {
                for input in inputs {
                    keys.insert(control("downmix.channel.\(input + 1)", "Channel \(input + 1)"))
                }
            }
        }
        if options.interval.time == .namedRanges, !options.retrying {
            keys.formUnion(ExportRangeFields.namedRangeShortcutTargets)
            for range in options.source.namedRanges {
                keys.insert(control("export.range." + range.id.uuidString, "Export " + range.name))
            }
        }
        return Array(keys)
    }

    private static func applicable(_ id: String?, to settings: EncoderSettings) -> Bool {
        switch id {
        case "encoder.resampling": settings.sampleRate != 0
        case "encoder.dither": settings.sampleType != .float32 && settings.sampleType != .float64
        case "encoder.mp3.quality": settings.mp3Mode == .variable
        case "encoder.vorbis.quality": settings.bitrate == 0
        case "encoder.bitrate": settings.encoding != .mp3 || settings.mp3Mode != .variable
        case "encoder.broadcastClock": settings.includeTags
        case "encoder.broadcastStart": settings.includeTags && settings.broadcastMode == .custom
        default: true
        }
    }
}
