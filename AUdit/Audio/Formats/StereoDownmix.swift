import AudioToolbox
import Foundation

enum StereoRoute: String, Codable, CaseIterable, Sendable {
    case left = "Left", right = "Right", both = "Both", off = "Off"
}

struct StereoDownmix {
    let weights: [(Double, Double)]

    init(channels: Int, labels: [AudioChannelLabel]?, manual: [StereoRoute]? = nil) throws {
        guard channels > 0, manual == nil || manual?.count == channels else {
            throw ToolFailure.problem("The routing must specify each source channel.")
        }
        let surround = sqrt(0.5)
        let coefficients: [(Double, Double)] = (0..<channels).map { index in
            if let manual {
                switch manual[index] {
                case .left: return (1, 0)
                case .right: return (0, 1)
                case .both: return (1, 1)
                case .off: return (0, 0)
                }
            }
            if let labels, labels.count == channels {
                switch labels[index] {
                case kAudioChannelLabel_Left, kAudioChannelLabel_LeftTotal, kAudioChannelLabel_HeadphonesLeft: return (1, 0)
                case kAudioChannelLabel_Right, kAudioChannelLabel_RightTotal, kAudioChannelLabel_HeadphonesRight: return (0, 1)
                case kAudioChannelLabel_Center, kAudioChannelLabel_Mono, kAudioChannelLabel_VerticalHeightCenter,
                     kAudioChannelLabel_TopCenterSurround, kAudioChannelLabel_CenterSurround, kAudioChannelLabel_TopBackCenter,
                     kAudioChannelLabel_CenterSurroundDirect, kAudioChannelLabel_CenterTopRear, kAudioChannelLabel_CenterBottom,
                     kAudioChannelLabel_DialogCentricMix, kAudioChannelLabel_Narration: return (surround, surround)
                case kAudioChannelLabel_LFEScreen, kAudioChannelLabel_LFE2, kAudioChannelLabel_LFE3, kAudioChannelLabel_Unused, kAudioChannelLabel_Haptic: return (0, 0)
                case kAudioChannelLabel_LeftSurround, kAudioChannelLabel_LeftSurroundDirect, kAudioChannelLabel_RearSurroundLeft,
                     kAudioChannelLabel_LeftCenter, kAudioChannelLabel_LeftWide, kAudioChannelLabel_VerticalHeightLeft,
                     kAudioChannelLabel_TopBackLeft, kAudioChannelLabel_LeftTopMiddle, kAudioChannelLabel_LeftTopRear,
                     kAudioChannelLabel_LeftSideSurround, kAudioChannelLabel_LeftBottom, kAudioChannelLabel_LeftTopSurround,
                     kAudioChannelLabel_LeftBackSurround, kAudioChannelLabel_LeftEdgeOfScreen: return (surround, 0)
                case kAudioChannelLabel_RightSurround, kAudioChannelLabel_RightSurroundDirect, kAudioChannelLabel_RearSurroundRight,
                     kAudioChannelLabel_RightCenter, kAudioChannelLabel_RightWide, kAudioChannelLabel_VerticalHeightRight,
                     kAudioChannelLabel_TopBackRight, kAudioChannelLabel_RightTopMiddle, kAudioChannelLabel_RightTopRear,
                     kAudioChannelLabel_RightSideSurround, kAudioChannelLabel_RightBottom, kAudioChannelLabel_RightTopSurround,
                     kAudioChannelLabel_RightBackSurround, kAudioChannelLabel_RightEdgeOfScreen: return (0, surround)
                default: break
                }
            }
            return index.isMultiple(of: 2) ? (1, 0) : (0, 1)
        }
        let left = coefficients.reduce(0) { $0 + $1.0 }, right = coefficients.reduce(0) { $0 + $1.1 }
        // One gain keeps the speaker image centred even for asymmetrical surroundings.
        let shared = max(1, max(left, right))
        // When both speaker labels and manual routing are absent, the discrete-channel fallback can
        // group tracks without assuming a surround speaker layout.
        let discrete = labels == nil && manual == nil
        weights = coefficients.map { ($0.0 / (discrete ? max(1, left) : shared), $0.1 / (discrete ? max(1, right) : shared)) }
    }

    func mix(_ samples: [Double], at frameOffset: Int) -> (Double, Double) {
        var left = 0.0, right = 0.0
        for index in weights.indices {
            let value = samples[frameOffset + index]
            left += value * weights[index].0
            right += value * weights[index].1
        }
        return (left, right)
    }

    static func needsStereoRemap(_ clip: AudioClip) -> Bool {
        guard clip.channelCount == 2, let labels = labels(clip) else { return false }
        return labels != [kAudioChannelLabel_Left, kAudioChannelLabel_Right]
    }

    static func labels(_ clip: AudioClip) -> [AudioChannelLabel]? {
        guard let layout = clip.sourceFormat?.channelLayout, layout.count >= 12 else { return nil }
        return layout.withUnsafeBytes { data in
            let tag = data.loadUnaligned(as: UInt32.self)
            if tag == kAudioChannelLayoutTag_UseChannelDescriptions { return descriptions(data, channels: clip.channelCount) }
            let bitmap = tag == kAudioChannelLayoutTag_UseChannelBitmap
            var specifier = bitmap ? data.loadUnaligned(fromByteOffset: 4, as: UInt32.self) : tag
            let property = bitmap ? kAudioFormatProperty_ChannelLayoutForBitmap : kAudioFormatProperty_ChannelLayoutForTag
            var size: UInt32 = 0
            guard AudioFormatGetPropertyInfo(property, 4, &specifier, &size) == noErr, size >= 12, size <= 1_048_576 else { return nil }
            var expanded = Data(count: Int(size))
            return expanded.withUnsafeMutableBytes { raw in
                guard AudioFormatGetProperty(property, 4, &specifier, &size, raw.baseAddress!) == noErr else { return nil }
                return descriptions(UnsafeRawBufferPointer(raw), channels: clip.channelCount)
            }
        }
    }

    private static func descriptions(_ bytes: UnsafeRawBufferPointer, channels: Int) -> [AudioChannelLabel]? {
        let stride = MemoryLayout<AudioChannelDescription>.stride
        guard bytes.count >= 12, bytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self) == channels, channels <= (bytes.count - 12) / stride else { return nil }
        let labels = (0..<channels).map { bytes.loadUnaligned(fromByteOffset: 12 + $0 * stride, as: UInt32.self) }
        return labels.allSatisfy { $0 == kAudioChannelLabel_Unknown || $0 == kAudioChannelLabel_Unused || $0 == kAudioChannelLabel_Discrete || $0 >= kAudioChannelLabel_Discrete_0 } ? nil : labels
    }

    static func speakerName(_ label: AudioChannelLabel) -> String? {
        switch label {
        case kAudioChannelLabel_Left: "Front left"
        case kAudioChannelLabel_Right: "Front right"
        case kAudioChannelLabel_Center: "Centre"
        case kAudioChannelLabel_LFEScreen: "Low-frequency effects"
        case kAudioChannelLabel_LeftSurround, kAudioChannelLabel_LeftSurroundDirect: "Left surround"
        case kAudioChannelLabel_RightSurround, kAudioChannelLabel_RightSurroundDirect: "Right surround"
        case kAudioChannelLabel_RearSurroundLeft: "Rear left"
        case kAudioChannelLabel_RearSurroundRight: "Rear right"
        case kAudioChannelLabel_CenterSurround: "Rear centre"
        default: nil
        }
    }

    static func layout(_ labels: [AudioChannelLabel]) -> Data {
        var data = Data()
        for word: UInt32 in [kAudioChannelLayoutTag_UseChannelDescriptions, 0, UInt32(labels.count)] {
            withUnsafeBytes(of: word) { data.append(contentsOf: $0) }
        }
        for label in labels {
            var description = AudioChannelDescription()
            description.mChannelLabel = label
            withUnsafeBytes(of: description) { data.append(contentsOf: $0) }
        }
        return data
    }

    /// FLAC and mapped Xiph streams have specified channel orders with no separate layout header.
    static func standardFileLayout(channels: Int) -> Data? {
        standardLabels(channels: channels).map(layout)
    }

    static func standardLabels(channels: Int) -> [AudioChannelLabel]? {
        let labels: [AudioChannelLabel]
        let front = [kAudioChannelLabel_Left, kAudioChannelLabel_Right]
        let frontThree = front + [kAudioChannelLabel_Center]
        let surround = [kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround]
        let side = [kAudioChannelLabel_LeftSurroundDirect, kAudioChannelLabel_RightSurroundDirect]
        let mainAndLFE = frontThree + [kAudioChannelLabel_LFEScreen]
        switch channels {
        case 3: labels = frontThree
        case 4: labels = front + surround
        case 5: labels = frontThree + surround
        case 6: labels = mainAndLFE + surround
        case 7: labels = mainAndLFE + [kAudioChannelLabel_CenterSurround] + side
        case 8: labels = mainAndLFE + surround + side
        default: return nil
        }
        return labels
    }

    /// Establish one internal order before the Xiph interleaver or FLAC writer runs.
    /// Matching a set by count alone silently sends bass to a surround or centre speaker.
    static func orderedForExport(_ source: AudioClip, encoding: AudioEncoding) throws -> AudioClip {
        // Preserve a source FLAC's explicit WAVE mask, including unusual
        // arrangements. WAVE mask bits travel in ascending speaker order.
        if encoding == .flac, source.sourceFormat?.containerTags["FLAC channel mask"] != nil {
            if let roles = labels(source), roles.allSatisfy({ (1...18).contains($0) }), Set(roles).count == roles.count {
                return try source.selectingChannels(roles.indices.sorted { roles[$0] < roles[$1] })
            }
            if source.sourceFormat?.channelLayout == OggCodec.Mapping.discreteLayout(channels: source.channelCount) {
                return source
            }
        }
        guard source.channelCount > 1, [.flac, .opus, .vorbis, .mp3].contains(encoding) else { return source }
        guard let roles = labels(source) else {
            if source.channelCount > 2, source.sourceFormat?.channelLayout != nil, encoding != .opus {
                throw AudioEditError.unsupportedEncoding("These channels have no speaker assignments. Use discrete Opus, export mono stems or choose a stereo mix.")
            }
            return source
        }
        let target = source.channelCount == 2 ? [kAudioChannelLabel_Left, kAudioChannelLabel_Right] :
            standardLabels(channels: source.channelCount)
        guard let target, Set(roles) == Set(target) else {
            throw AudioEditError.unsupportedEncoding("The selected speakers do not match this format. Export individual mono files or choose stereo routing.")
        }
        return try source.selectingChannels(target.compactMap { roles.firstIndex(of: $0) })
    }

    /// Weight the programme by speaker role. Selecting or reordering a subset
    /// must never move the LFE exclusion to a different physical channel.
    static func programmeWeight(_ role: AudioChannelLabel) -> Double {
        switch role {
        case kAudioChannelLabel_LFEScreen, kAudioChannelLabel_LFE2, kAudioChannelLabel_LFE3,
             kAudioChannelLabel_Unused, kAudioChannelLabel_Haptic: 0
        case kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround,
             kAudioChannelLabel_LeftSurroundDirect, kAudioChannelLabel_RightSurroundDirect,
             kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_RearSurroundRight,
             kAudioChannelLabel_LeftSideSurround, kAudioChannelLabel_RightSideSurround,
             kAudioChannelLabel_LeftBackSurround, kAudioChannelLabel_RightBackSurround,
             kAudioChannelLabel_CenterSurround, kAudioChannelLabel_CenterSurroundDirect: 1.41
        default: 1
        }
    }
}
