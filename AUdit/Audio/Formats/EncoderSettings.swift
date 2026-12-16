import AudioToolbox
import Foundation

struct EncoderSettings: Equatable, Codable, Sendable {
    enum SampleType: String, Codable, CaseIterable, Sendable {
        case source = "Match source"
        case int8 = "8-bit PCM"
        case int16 = "16-bit PCM"
        case int20 = "20-bit PCM"
        case int24 = "24-bit PCM"
        case int32 = "32-bit PCM"
        case float32 = "32-bit float"
        case float64 = "64-bit float"

        var bits: Int? {
            switch self {
            case .source: nil
            case .int8: 8
            case .int16: 16
            case .int20: 20
            case .int24: 24
            case .int32, .float32: 32
            case .float64: 64
            }
        }
    }

    enum ConversionQuality: String, Codable, CaseIterable, Sendable {
        case maximum = "Maximum"
        case high = "High"
        case medium = "Medium"
        case low = "Low"
    }

    enum MP3Mode: String, Codable, CaseIterable, Sendable {
        case variable = "Variable quality"
        case constant = "Constant bitrate"
        case average = "Average bitrate"
    }

    enum BroadcastMode: String, Codable, CaseIterable, Sendable {
        case source = "Follow the source"
        case custom = "Set a new origin"
        case omit = "Remove bext and iXML"
    }

    var encoding: AudioEncoding
    var sampleRate = 0
    // Nil is the original highest-quality conversion and source-tag policy.
    // Older encoder profiles and saved batch jobs keep both behaviours.
    var conversionQuality: ConversionQuality?
    var includePrivateTags: Bool?
    var channels = 0
    var stereoRouting: [StereoRoute]?
    var sampleType = SampleType.source
    var dither = false
    var includeTags = true
    // Optional for compatibility with saved encoder profiles.
    var broadcastMode: BroadcastMode?
    var broadcastStart: UInt64?
    var includeArtwork = true
    var includeCues = true
    var mp3Mode = MP3Mode.variable
    var mp3Quality = 2
    var bitrate = 0 // Bits per second. Zero uses the encoder's automatic choice.
    var flacCompression = 5
    var vorbisQuality = 55
    var sourceAACFormatID: UInt32?
    var aacQuality = 96 // AVAudioQuality.high

    static func defaults(for encoding: AudioEncoding, in defaults: UserDefaults = .standard) -> Self {
        let base = decoded(defaults.data(forKey: key(encoding)), for: encoding) ?? Self(encoding: encoding)
        guard let overrides = ProjectEncoderOverrides.read(encoding, in: defaults) else { return base }
        return overrides.applying(to: base)
    }

    static func decoded(_ data: Data?, for encoding: AudioEncoding) -> Self? {
        guard let data, let value = try? JSONDecoder().decode(Self.self, from: data),
              value.encoding == encoding, (try? value.validate()) != nil else { return nil }
        return value
    }

    func save(in defaults: UserDefaults) {
        guard (try? validate()) != nil, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key(encoding))
    }

    static func key(_ encoding: AudioEncoding) -> String { "encoder.defaults." + encoding.rawValue }

    var sampleTypes: [SampleType] {
        switch encoding {
        case .wave, .aiff: [.source, .int8, .int16, .int24, .int32, .float32, .float64]
        case .flac: [.source, .int8, .int16, .int20, .int24, .int32]
        case .alac: [.source, .int16, .int20, .int24, .int32]
        default: []
        }
    }

    var sampleRates: [Int] {
        switch encoding {
        case .mp3: [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000]
        case .opus: [48_000] // Opus decoders always produce 48 kHz.
        case .aac: [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 64_000, 88_200, 96_000]
        default: [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
        }
    }

    static let aacFormats = [kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2,
                             kAudioFormatMPEG4AAC_LD, kAudioFormatMPEG4AAC_ELD, kAudioFormatMPEG4AAC_ELD_SBR,
                             kAudioFormatMPEG4AAC_ELD_V2]

    func validate() throws {
        guard sourceAACFormatID.map(Self.aacFormats.contains) ?? true, (sampleRate == 0 || sampleRates.contains(sampleRate)), (0...2).contains(channels),
              sampleType == .source || sampleTypes.contains(sampleType),
              (0...8).contains(flacCompression), (0...9).contains(mp3Quality), (-10...100).contains(vorbisQuality),
              [0, 32, 64, 96, 127].contains(aacQuality), (0...2_048_000).contains(bitrate) else {
            throw AudioEditError.invalidParameter
        }
    }

    func prepare(_ clip: AudioClip) throws -> AudioClip {
        try validate()
        var routed = clip
        let routeStereo = channels == 2 && ((stereoRouting != nil && stereoRouting != [.left, .right]) || StereoDownmix.needsStereoRemap(clip))
        if channels > 0 && (channels != clip.channelCount || routeStereo) {
            let input: TrackFormat = channels == 1 || clip.channelCount == 1 ? .mono : .stereo
            routed = try clip.convertedTrackAudio(from: input, to: channels == 1 ? .mono : .stereo, routing: channels == 2 ? stereoRouting : nil)
        }
        routed = try StereoDownmix.orderedForExport(routed, encoding: encoding)
        var result = try routed.converted(toSampleRate: sampleRate == 0 ? clip.sampleRate : Double(sampleRate),
                                          channels: routed.channelCount, quality: conversionQuality ?? .maximum)
        if !includeCues { result.cuePoints = [] }
        if encoding == .wave, includeTags, broadcastMode == .custom, result.sourceFormat == nil {
            result.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM,
                                        bits: 24, floatingPoint: false, metadata: [:])
        }
        guard var source = result.sourceFormat else { return result }
        if encoding == .wave, includeTags { try source.prepareClock(self, rate: result.sampleRate) }
        // FLAC disc layouts and AUdit markers share the tag dictionary. Keep their inclusion tied
        // to the cue setting even when ordinary tags are disabled.
        let cueKeys = [FLACDiscLayout.nativeKey, FLACDiscLayout.textKey, FLACDiscLayout.markerKey, EncodedFileMetadata.flacCueSheetPresent]
        let privateTags = includePrivateTags ?? includeTags
        if !privateTags {
            source.containerTags = source.containerTags.filter {
                cueKeys.contains($0.key) || (broadcastMode == .custom && $0.key == "bext")
            }
            // A raw dictionary can contain unrecognised fields alongside
            // the supported text. Transfer only known public fields.
            if includePrivateTags == false { source.metadata = [:] }
        }
        if !includeTags {
            source.metadata = [:]
            if privateTags {
                // Legacy title and artist chunks are independent of richer
                // tag blocks. Patch standard fields inside the latter too.
                for key in ["LIST", "NAME", "AUTH", "(c) ", "ANNO", "ID3v1"] { source.containerTags[key] = nil }
                if var info = source.fileInformation {
                    info.changedFields.formUnion(info.values.text.keys)
                    info.values.text = [:]
                    source.fileInformation = info
                }
            } else {
                source.fileInformation?.values.text = [:]
                source.fileInformation?.changedFields = []
            }
        }
        if !includeCues {
            for key in cueKeys { source.containerTags.removeValue(forKey: key) }
        }
        if !includeArtwork {
            source.fileInformation?.values.artwork = nil
            source.fileInformation?.values.mime = nil
            source.fileInformation?.artworkChanged = false
        }
        result.sourceFormat = source
        return result
    }

    func integerDepth(for clip: AudioClip) -> Int {
        if let bits = sampleType.bits { return bits }
        let bits = clip.sourceFormat?.bits ?? 0
        let source = bits > 0 ? bits : 24
        switch encoding {
        case .flac: return min(32, max(4, source))
        case .alac: return [16, 20, 24, 32].first { $0 >= source } ?? 32
        default: return [8, 16, 24, 32].first { $0 >= source } ?? 32
        }
    }

    func floatDepth(for clip: AudioClip) -> Int? {
        if sampleType == .float32 { return 32 }
        if sampleType == .float64 { return 64 }
        guard sampleType == .source, let source = clip.sourceFormat, source.formatID == kAudioFormatLinearPCM,
              source.floatingPoint else { return nil }
        return source.bits
    }

    func shouldDither(_ clip: AudioClip, bits: Int) -> Bool {
        guard dither, !sampleTypes.isEmpty else { return false }
        if [.wave, .aiff].contains(encoding), floatDepth(for: clip) != nil { return false }
        guard let source = clip.sourceFormat, !source.floatingPoint, source.bits > 0 else { return true }
        if bits < source.bits || (sampleRate != 0 && Double(sampleRate) != clip.sampleRate) { return true }
        if channels == 1 { return clip.channelCount > 1 }
        // A permutation, a copied channel or mono duplication needs no
        // extra precision. Only a matrix with non-integral weights does.
        guard channels == 2, clip.channelCount > 1,
              let matrix = try? StereoDownmix(channels: clip.channelCount, labels: StereoDownmix.labels(clip), manual: stereoRouting)
        else { return false }
        return matrix.weights.contains { ($0.0 > 0 && $0.0 < 1) || ($0.1 > 0 && $0.1 < 1) }
    }
}

extension AudioEncoding {
    var displayName: String {
        switch self {
        case .wave: "WAV"
        case .aiff: "AIFF"
        case .flac: "FLAC"
        case .mp3: "MP3"
        case .aac: "AAC (M4A)"
        case .alac: "Apple Lossless (M4A)"
        case .opus: "Opus"
        case .vorbis: "Ogg Vorbis"
        }
    }
}

/// TPDF dither has a peak-to-peak amplitude of two destination quantization steps.
struct PCMQuantizer {
    let scale: Double
    let dither: Bool
    private var state: UInt64

    init(bits: Int, dither: Bool, seed: UInt64? = nil) {
        scale = pow(2, Double(bits - 1))
        self.dither = dither
        state = seed ?? (dither ? UInt64.random(in: 1...UInt64.max) : 1)
    }

    private mutating func uniform() -> Double {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return Double((state &* 2_685_821_657_736_338_717) >> 11) / 9_007_199_254_740_992
    }

    mutating func quantize(_ sample: Double) -> Int64 {
        // Subtract two uniform samples to create triangular dither in quantizer units, before
        // rounding to the integer sample grid.
        let offset = dither ? uniform() - uniform() : 0
        let value = (sample.isFinite ? sample : 0) * scale + offset
        return Int64(min(scale - 1, max(-scale, value.rounded())))
    }
}
