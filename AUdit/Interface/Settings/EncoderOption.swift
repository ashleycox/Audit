import Foundation

/// The same fields drive search, per-field resets, and the defaults editor.
struct EncoderOption: Identifiable {
    let id: String
    let label: String
    let keywords: String
    let value: (EncoderSettings) -> String
    let changed: (EncoderSettings) -> Bool
    let reset: (inout EncoderSettings) -> Void
    let differs: (EncoderSettings, EncoderSettings) -> Bool
    let copy: (EncoderSettings, inout EncoderSettings) -> Void

    init<Value: Equatable>(_ id: String, _ label: String, _ key: WritableKeyPath<EncoderSettings, Value>,
                           aliases: String = "", display: @escaping (Value) -> String) {
        self.id = id
        self.label = label
        keywords = aliases
        value = { display($0[keyPath: key]) }
        // Use typed values for inheritance. Display formatting may round two
        // distinct values to the same text, or use a different locale.
        differs = { $0[keyPath: key] != $1[keyPath: key] }
        copy = { $1[keyPath: key] = $0[keyPath: key] }
        changed = { $0[keyPath: key] != EncoderSettings(encoding: $0.encoding)[keyPath: key] }
        reset = { $0[keyPath: key] = EncoderSettings(encoding: $0.encoding)[keyPath: key] }
    }

    static func supported(by encoding: AudioEncoding) -> [Self] {
        let flag: (Bool) -> String = { $0 ? "On" : "Off" }
        var fields: [Self] = []
        if encoding != .opus {
            fields.append(.init("encoder.sampleRate", "Sample rate", \.sampleRate, aliases: "Hz frequency") {
                $0 == 0 ? "Match sound" : $0.formatted() + " Hz"
            })
            fields.append(.init("encoder.resampling", "Resampling quality", \.conversionQuality, aliases: "conversion") {
                ($0 ?? .maximum).rawValue
            })
        }
        fields.append(.init("encoder.channels", "Channels", \.channels, aliases: "mono stereo layout") {
            $0 == 0 ? "Match sound" : $0 == 1 ? "Mono" : "Stereo"
        })
        if !EncoderSettings(encoding: encoding).sampleTypes.isEmpty {
            fields.append(.init("encoder.sampleFormat", "Sample format", \.sampleType, aliases: "bit depth precision PCM") { $0.rawValue })
            fields.append(.init("encoder.dither", "Dither", \.dither, aliases: "integer precision", display: flag))
        }
        switch encoding {
        case .flac:
            fields.append(.init("encoder.flac.compression", "Compression level", \.flacCompression) { $0.formatted() })
        case .mp3:
            fields.append(.init("encoder.mp3.mode", "MP3 mode", \.mp3Mode, aliases: "constant average variable CBR ABR VBR") { $0.rawValue })
            fields.append(.init("encoder.mp3.quality", "Variable quality", \.mp3Quality, aliases: "VBR") { $0.formatted() })
        case .aac:
            fields.append(.init("encoder.aac.quality", "Encoder quality", \.aacQuality) {
                [0: "Minimum", 32: "Low", 64: "Medium", 96: "High", 127: "Maximum"][$0] ?? $0.formatted()
            })
        case .vorbis:
            fields.append(.init("encoder.vorbis.quality", "Vorbis quality", \.vorbisQuality) { (Double($0) / 10).formatted() })
        case .wave, .aiff, .alac, .opus: break
        }
        if [.mp3, .aac, .vorbis, .opus].contains(encoding) {
            fields.append(.init("encoder.bitrate", "Target bitrate", \.bitrate, aliases: "bit rate kbps") {
                $0 == 0 ? (encoding == .vorbis ? "Use quality setting" : "Automatic") : ($0 / 1_000).formatted() + " kbps"
            })
        }
        fields.append(.init("encoder.includeTags", "Include text tags", \.includeTags, aliases: "metadata", display: flag))
        if encoding == .wave {
            fields.append(.init("encoder.broadcastClock", "Broadcast WAV clock", \.broadcastMode, aliases: "bext iXML BWF") {
                ($0 ?? .source).rawValue
            })
            fields.append(.init("encoder.broadcastStart", "Start frame at output rate", \.broadcastStart, aliases: "time reference") {
                String($0 ?? 0)
            })
        }
        fields.append(.init("encoder.includeArtwork", "Include cover artwork", \.includeArtwork, aliases: "image album art", display: flag))
        if [.wave, .aiff, .flac, .aac, .alac, .mp3].contains(encoding) {
            fields.append(.init("encoder.includeCues", "Include markers", \.includeCues, aliases: "markers", display: flag))
        }
        return fields
    }

    // A field can belong to an encoding yet depend on another setting. The returned
    // identifier lets search direct focus to that prerequisite.
    func prerequisite(in settings: EncoderSettings) -> (id: String, message: String)? {
        switch id {
        case "encoder.resampling" where settings.sampleRate == 0:
            ("encoder.sampleRate", "Choose a sample rate to set resampling quality.")
        case "encoder.broadcastClock" where !settings.includeTags, "encoder.broadcastStart" where !settings.includeTags:
            ("encoder.includeTags", "Turn on Include text tags to set the Broadcast WAV clock.")
        case "encoder.broadcastStart" where settings.broadcastMode != .custom:
            ("encoder.broadcastClock", "Choose Set a new origin to enter a start frame.")
        case "encoder.bitrate" where settings.encoding == .mp3 && settings.mp3Mode == .variable:
            ("encoder.mp3.mode", "Choose Constant bitrate or Average bitrate under MP3 mode to set a target bitrate.")
        case "encoder.mp3.quality" where settings.mp3Mode != .variable:
            ("encoder.mp3.mode", "Choose Variable quality under MP3 mode to set its quality.")
        case "encoder.vorbis.quality" where settings.bitrate != 0:
            ("encoder.bitrate", "Choose Use quality setting under Target bitrate to set Vorbis quality.")
        case "encoder.dither" where [.float32, .float64].contains(settings.sampleType):
            ("encoder.sampleFormat", "Choose an integer sample format to use dither.")
        default: nil
        }
    }
}
