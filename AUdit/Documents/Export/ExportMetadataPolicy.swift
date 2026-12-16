import Foundation

/// A saved rule can defer to each encoder or override it for all checked
/// formats. The answers for a particular export never enter the library.
struct ExportMetadataPolicy: Codable, Equatable, Sendable {
    enum Field: String, Codable, CaseIterable, Sendable {
        case text, artwork, markers, privateTags, unsupported
        var label: String {
            switch self {
            case .text: "Text tags"
            case .artwork: "Cover artwork"
            case .markers: "Markers"
            case .privateTags: "Private tags"
            case .unsupported: "Unsupported fields"
            }
        }
    }

    enum Rule: String, Codable, CaseIterable, Sendable {
        case encoder = "Use encoder settings"
        case preserve = "Preserve"
        case omit = "Omit"
        case ask = "Ask"
    }

    private var rules: [Field: Rule] = [:]
    subscript(_ field: Field) -> Rule {
        get { rules[field] ?? .encoder }
        set { rules[field] = newValue == .encoder ? nil : newValue }
    }

    struct Resolution: Sendable {
        let settings: EncoderSettings
        let warnings: [String]
        let questions: Set<Field>
        let blocked: Bool

        var issue: String? {
            if blocked { return "Choose a format that supports the required metadata, or change the metadata rules." }
            if !questions.isEmpty { return "Answer the questions in Metadata Rules before exporting." }
            return nil
        }
    }

    func resolve(_ settings: EncoderSettings, source: ExportSource, answers: [Field: Bool] = [:]) -> Resolution {
        var effective = settings
        var questions: Set<Field> = []
        var warnings: [String] = []
        let codec = settings.encoding

        func choice(_ field: Field, present: Bool, fallback: Bool) -> Bool {
            switch self[field] {
            case .encoder: return fallback
            case .omit: return false
            case .preserve: return true
            case .ask:
                if let answer = answers[field] { return answer }
                if present { questions.insert(field) }
                return fallback
            }
        }

        let hasMarkers: Bool
        switch source {
        case .timeline(let project, _, _):
            hasMarkers = !project.mixCues.isEmpty
        case .waveform(let clip, _, _):
            hasMarkers = !clip.cuePoints.isEmpty
            let format = clip.sourceFormat
            let text = format?.fileInformation?.values.text.isEmpty == false || format?.metadata.isEmpty == false
            let artwork = format?.fileInformation?.values.artwork != nil
            let native = format?.containerTags.keys.contains { key in
                ![FLACDiscLayout.nativeKey, FLACDiscLayout.textKey, FLACDiscLayout.markerKey,
                  EncodedFileMetadata.flacCueSheetPresent, "FLAC channel mask"].contains(key)
            } == true
            effective.includeTags = choice(.text, present: text, fallback: settings.includeTags)
            effective.includeArtwork = choice(.artwork, present: artwork, fallback: settings.includeArtwork)
            if self[.privateTags] != .encoder {
                effective.includePrivateTags = choice(.privateTags, present: native, fallback: effective.includeTags)
            }
            if native, effective.includePrivateTags ?? effective.includeTags {
                let ext = format?.fileExtension ?? ""
                let original = try? AudioFiles.inferredEncoding(URL(fileURLWithPath: "source." + ext), clip: clip)
                let compatible = original == codec || (original?.fileExtension == codec.fileExtension)
                    || ([AudioEncoding.opus, .vorbis].contains(codec) && [.opus, .vorbis].contains(original))
                if !compatible {
                    warnings.append("Private tags in the original container cannot be copied to " + codec.exportName + ".")
                }
            }
        }
        effective.includeCues = choice(.markers, present: hasMarkers, fallback: settings.includeCues)
        if hasMarkers && effective.includeCues && [.opus, .vorbis].contains(codec) {
            warnings.append(codec.exportName + " cannot store these markers.")
        }
        let blocked = !warnings.isEmpty && choice(.unsupported, present: true, fallback: false)
        return Resolution(settings: effective, warnings: warnings, questions: questions, blocked: blocked)
    }
}
