import Accelerate
import AVFAudio
import AudioToolbox
import Darwin
import Foundation

enum AudioEncoding: String, Codable, CaseIterable, Sendable {
    case wave, aiff, flac, mp3, aac, alac, opus, vorbis

    var fileExtension: String {
        switch self {
        case .wave: "wav"
        case .vorbis: "ogg"
        case .aac, .alac: "m4a"
        case .aiff, .flac, .mp3, .opus: rawValue
        }
    }
}

enum AudioFiles {
    struct WrittenFileIdentity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int

        init(at url: URL) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
        }
    }

    struct WrittenFormat: Sendable {
        let sampleRate: Double
        let channels: Int
        let frames: Int
        let cues: [AudioClip.Cue]
        let identity: WrittenFileIdentity
        let speakers: [UInt32]?
        let broadcastReference: UInt64?
        let xmlReference: UInt64?
    }

    static func read(_ url: URL) throws -> AudioClip {
        var clip = try decode(url)
        if clip.sourceFormat != nil { clip.sourceFormat?.fileInformation = try EmbeddedSoundInfo.read(url) }
        return clip
    }

    private static func decode(_ url: URL) throws -> AudioClip {
        if ["ogg", "oga", "opus"].contains(url.pathExtension.lowercased()) { return try OggCodec.read(url) }
        if url.pathExtension.lowercased() == "flac" {
            var clip = try FLACCodec.read(url)
            let format = try FLACCodec.format(of: url)
            clip.sourceFormat = .init(fileExtension: "flac", formatID: kAudioFormatFLAC, bits: format.bits,
                                      floatingPoint: false, metadata: metadata(of: url), channelLayout: StereoDownmix.standardFileLayout(channels: clip.channelCount),
                                      containerTags: try EncodedFileMetadata.read(url, encoding: .flac))
            if let bytes = clip.sourceFormat?.containerTags["FLAC channel mask"] {
                let value = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard let mask = UInt32(value.hasPrefix("0x") ? String(value.dropFirst(2)) : value, radix: 16),
                      mask == 0 || (mask.nonzeroBitCount == clip.channelCount && mask < 1 << 18) else {
                    throw AudioEditError.unsupportedEncoding("The FLAC speaker mask does not describe its channels.")
                }
                // The eighteen defined WAVE bits correspond to the first
                // eighteen Core Audio channel labels in ascending bit order.
                let count = clip.channelCount
                clip.sourceFormat?.channelLayout = mask == 0 ? OggCodec.Mapping.discreteLayout(channels: count) :
                    StereoDownmix.layout((0..<18).compactMap { mask & (1 << $0) == 0 ? nil : UInt32($0 + 1) })
            }
            FLACDiscLayout.loadCues(into: &clip)
            return clip
        }
        let opened = try AVAudioFile(forReading: url)
        let desc = opened.fileFormat.streamDescription.pointee
        let expected = opened.length
        var clip: AudioClip
        if desc.mFormatID == kAudioFormatLinearPCM {
            clip = try LinearPCM.read(url)
        } else {
            clip = try decodeCompressed(url, lossless: [kAudioFormatAppleLossless, kAudioFormatFLAC].contains(desc.mFormatID))
        }
        if [kAudioFormatLinearPCM, kAudioFormatAppleLossless, kAudioFormatFLAC].contains(desc.mFormatID),
           clip.frameCount != expected { throw AudioEditError.unreadableAudio }
        let info = metadata(of: url)
        let container = try ContainerMarkers.read(url)
        clip.cuePoints = container.cues.filter { (0...clip.frameCount).contains($0.frame) }

        clip.sourceFormat = .init(fileExtension: url.pathExtension.lowercased(), formatID: desc.mFormatID,
                                  bits: sourceBits(desc, url: url), floatingPoint: desc.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                                  metadata: info, channelLayout: opened.fileFormat.settings[AVChannelLayoutKey] as? Data,
                                  containerTags: container.tags)
        clip.sourceFormat?.readXMLClock(rate: desc.mSampleRate)
        if let encoding = try? inferredEncoding(url, clip: clip) {
            let tags = try EncodedFileMetadata.read(url, encoding: encoding)
            clip.sourceFormat?.containerTags.merge(tags) { _, new in new }
            if let chapters = try? AudioChapters.read(tags, encoding: encoding), !chapters.isEmpty {
                clip.cuePoints = AudioChapters.cues(chapters, encoding: encoding, rate: clip.sampleRate, frames: clip.frameCount)
            }
        }
        return clip
    }

    static let flacCueSheetWarning = "Replacing this FLAC will discard the embedded cue sheet’s track and index information. To keep the original, choose a different filename."

    struct CueSheetReplacementRequiresConfirmation: LocalizedError {
        var errorDescription: String? { AudioFiles.flacCueSheetWarning }
    }

    static func overwriteNotice(_ clip: AudioClip, encoding: AudioEncoding, includeSourceCueSheet: Bool = true) -> String? {
        guard let source = clip.sourceFormat else { return nil }
        var changes: [String] = []
        if (encoding == .wave || encoding == .aiff) && source.formatID != kAudioFormatLinearPCM {
            changes.append("The audio will be converted to linear PCM.")
        }
        if [.mp3, .aac, .opus, .vorbis].contains(encoding) {
            changes.append("Saving will re-encode the audio using lossy compression.")
        }
        if includeSourceCueSheet, source.containerTags[EncodedFileMetadata.flacCueSheetPresent] != nil,
           encoding != .flac || FLACDiscLayout.metadata(for: clip).losesSheet {
            changes.append(flacCueSheetWarning)
        }
        if !clip.cuePoints.isEmpty && ![.wave, .aiff, .flac, .aac, .alac, .mp3].contains(encoding) {
            changes.append("This export will omit the document’s markers.")
        }
        return changes.isEmpty ? nil : changes.joined(separator: " ")
    }

    static func discReplacementNeedsConsent(at url: URL, with clip: AudioClip, encoding: AudioEncoding) throws -> Bool {
        guard try EncodedFileMetadata.flacCueSheetInDestination(url) else { return false }
        guard encoding == .flac, let original = clip.sourceFormat?.containerTags else { return true }
        let replacement = FLACDiscLayout.metadata(for: clip)
        guard !replacement.losesSheet else { return true }
        let destination = try EncodedFileMetadata.read(url, encoding: .flac)
        return [FLACDiscLayout.nativeKey, FLACDiscLayout.textKey].contains { key in
            guard let sheet = destination[key] else { return false }
            return replacement.tags[key] == nil || (sheet != original[key] && sheet != replacement.tags[key])
        }
    }

    private static func sourceBits(_ desc: AudioStreamBasicDescription, url: URL) -> Int {
        if desc.mBitsPerChannel > 0 { return Int(desc.mBitsPerChannel) }
        if desc.mFormatID == kAudioFormatAppleLossless || desc.mFormatID == kAudioFormatFLAC {
            switch desc.mFormatFlags {
            case 1: return 16
            case 2: return 20
            case 3: return 24
            case 4: return 32
            default: break
            }
        }
        if desc.mFormatID == kAudioFormatFLAC,
           let reader = try? FileHandle(forReadingFrom: url) {
            defer { try? reader.close() }
            if let header = try? reader.read(upToCount: 42), header.count == 42,
               header.prefix(4) == Data("fLaC".utf8), header[4] & 0x7f == 0 {
                return Int((header[20] & 1) << 4 | (header[21] >> 4)) + 1
            }
        }
        return 0
    }

    private static func decodeCompressed(_ url: URL, lossless: Bool) throws -> AudioClip {
        // For integer lossless sources, read Int32 before widening to Double. A Float32
        // intermediate would discard precision from high-bit-depth audio.
        let file = try AVAudioFile(forReading: url, commonFormat: lossless ? .pcmFormatInt32 : .pcmFormatFloat32, interleaved: true)
        let format = file.processingFormat
        let channels = Int(format.channelCount)
        let spool = try AudioSpool(sampleRate: format.sampleRate, channels: channels)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_192) else { throw AudioEditError.invalidFormat }
        var decoded = [Double](repeating: 0, count: Int(buffer.frameCapacity) * channels)
        while true {
            try Task.checkCancellation()
            do { try file.read(into: buffer) } catch let error as NSError where error.domain == NSOSStatusErrorDomain && error.code == -39 {
                break
            }
            guard buffer.frameLength > 0 else { break }
            let audio = buffer.audioBufferList.pointee.mBuffers
            let count = Int(buffer.frameLength) * channels
            guard let bytes = audio.mData, Int(audio.mDataByteSize) == count * 4 else { throw AudioEditError.unreadableAudio }
            try decoded.withUnsafeMutableBufferPointer { output in
                let dst = output.baseAddress!, n = vDSP_Length(count)
                if lossless {
                    // Divide the signed Int32 range by 2 to the power of 31 so its negative limit
                    // maps to minus one. Widening to Double preserves the low bits of the decoded
                    // sample.
                    var scale = 1.0 / 2_147_483_648
                    vDSP_vflt32D(bytes.assumingMemoryBound(to: Int32.self), 1, dst, 1, n)
                    vDSP_vsmulD(dst, 1, &scale, dst, 1, n)
                } else {
                    vDSP_vspdp(bytes.assumingMemoryBound(to: Float.self), 1, dst, 1, n)
                }
                try spool.append(.init(start: dst, count: count * MemoryLayout<Double>.stride))
            }
        }
        return try spool.finish()
    }

    /// The staged file is closed and reopened before it atomically replaces an existing destination.
    @discardableResult static func write(_ input: AudioClip, to url: URL, encoding explicit: AudioEncoding? = nil,
                      allowingCueSheetReplacement: Bool = false, settings: EncoderSettings? = nil,
                      beforePublishing: ((URL) throws -> Void)? = nil) throws -> WrittenFormat {
        let encoding = try explicit ?? settings?.encoding ?? inferredEncoding(url, clip: input)
        let options = settings ?? EncoderSettings(encoding: encoding)
        guard options.encoding == encoding else { throw AudioEditError.invalidParameter }
        let clip = try options.prepare(input)
        let dither = options.shouldDither(input, bits: options.integerDepth(for: input))
        // Keep the stage alongside the destination. Encoders and tag writers can finish and
        // validation can reopen it before the destination path changes.
        let staging = url.deletingLastPathComponent().appendingPathComponent(".AUdit-" + UUID().uuidString)
            .appendingPathExtension(encoding.fileExtension)
        let manager = FileManager.default
        defer { try? manager.removeItem(at: staging) }
        if encoding == .wave || encoding == .aiff {
            try LinearPCM.write(clip, to: staging, wave: encoding == .wave, settings: options, dither: dither)
        } else if encoding == .flac {
            try FLACCodec.encode(clip, to: staging, settings: options, dither: dither)
        } else if encoding == .opus || encoding == .vorbis {
            try OggCodec.encode(clip, to: staging, settings: options)
        } else if encoding == .mp3 {
            try MP3Encoder.encode(clip, to: staging, settings: options)
        } else {
            try writeCoreAudio(clip, to: staging, settings: options, dither: dither)
        }
        try Task.checkCancellation()
        let originalEncoding = try? inferredEncoding(URL(fileURLWithPath: "source." + (clip.sourceFormat?.fileExtension ?? "")), clip: clip)
        let sameContainer = originalEncoding == encoding || ([AudioEncoding.aac, .alac].contains(encoding) && [.aac, .alac].contains(originalEncoding))
        var tags = sameContainer ? clip.sourceFormat?.containerTags ?? [:] : [:]
        if encoding == .wave, options.includeTags, options.broadcastMode == .custom {
            // Newly created clocks also apply to mixes and format conversions.
            tags["bext"] = clip.sourceFormat?.containerTags["bext"]
        }
        if encoding == .flac {
            if sameContainer { tags = FLACDiscLayout.metadata(for: clip).tags }
            // Speaker roles are technical information, independent of Include
            // text tags. Never copy a stale mask after a change in channel count.
            tags["FLAC channel mask"] = nil
            if input.sourceFormat?.containerTags["FLAC channel mask"] != nil {
                if let roles = StereoDownmix.labels(clip), roles.allSatisfy({ (1...18).contains($0) }) {
                    let mask = roles.reduce(UInt32(0)) { $0 | (1 << ($1 - 1)) }
                    tags["FLAC channel mask"] = Data(("0x" + String(mask, radix: 16)).utf8)
                } else if clip.sourceFormat?.channelLayout == OggCodec.Mapping.discreteLayout(channels: clip.channelCount) {
                    tags["FLAC channel mask"] = Data("0x0".utf8)
                }
            }
            tags[FLACDiscLayout.markerKey] = clip.cuePoints.isEmpty ? nil : try JSONEncoder().encode(
                clip.cuePoints.map { FLACDiscLayout.Marker(frame: $0.frame, name: $0.name) })
        }
        // Prefer the original container's richer tags when available. The generic audio-file
        // dictionary is the fallback for sources without richer metadata.
        if tags.isEmpty, clip.sourceFormat?.fileInformation == nil, encoding != .flac, let metadata = clip.sourceFormat?.metadata {
            let technical = ["approximate duration in seconds", "source bitrate", "source encoder"]
            let text = metadata.filter { !technical.contains($0.key.lowercased()) }
            if !text.isEmpty { try writeMetadata(text, to: staging) }
        }
        if encoding == .wave || encoding == .aiff {
            try ContainerMarkers.append(to: staging, wave: encoding == .wave, frameCount: clip.frameCount, cues: clip.cuePoints,
                                        tags: tags)
        } else {
            try EncodedFileMetadata.apply(tags, to: staging, encoding: encoding)
        }
        try clip.sourceFormat?.fileInformation?.write(to: staging, transferring: !sameContainer || tags.isEmpty || !options.includeTags || options.includePrivateTags == false)
        if !options.includeArtwork && (options.includePrivateTags ?? options.includeTags) &&
            (tags.keys.contains(where: { ["ID3 ", "id3 ", "ID3v2", "udta", "FLAC tags", "Ogg comments"].contains($0) })
                || ([AudioEncoding.opus, .vorbis].contains(encoding) && clip.sourceFormat?.containerTags["Ogg comments"] != nil)) {
            try EmbeddedSoundInfo.removeArtwork(from: staging)
        }
        let writtenCues = try EncodedFileMetadata.writeChapters(clip, to: staging, encoding: encoding)
        if encoding == .aac { try EncodedFileMetadata.setAACPresentation(staging, frames: clip.frameCount, rate: clip.sampleRate) }
        if encoding == .vorbis || encoding == .opus {
            let format = try OggCodec.format(of: staging)
            let duration = Double(clip.frameCount) / clip.sampleRate
            guard format.channels == clip.channelCount,
                  abs(Double(format.frames) - duration * format.sampleRate) <= 1 else { throw AudioEditError.unreadableAudio }
        } else if encoding == .flac {
            try FLACCodec.verify(staging, against: clip)
        } else {
            let file = try AVAudioFile(forReading: staging)
            guard Int(file.fileFormat.channelCount) == clip.channelCount,
                  file.length > 0 || clip.frameCount == 0 else { throw AudioEditError.unreadableAudio }
            if [.wave, .aiff, .alac].contains(encoding) {
                guard file.fileFormat.sampleRate == clip.sampleRate, file.length == clip.frameCount else {
                    throw AudioEditError.unreadableAudio
                }
            }
            file.close()
        }
        if clip.frameCount == 0 {
            let reopened = try decode(staging)
            guard reopened.frameCount == 0, reopened.channelCount == clip.channelCount else {
                throw AudioEditError.unsupportedEncoding("This encoder cannot store an empty sound. Choose WAV or AIFF, or add audio.")
            }
        }
        try Task.checkCancellation()
        try beforePublishing?(staging)
        // The saved revision records the identity of the validated file that is about to move into
        // place.
        let identity = try WrittenFileIdentity(at: staging)
        if manager.fileExists(atPath: url.path) {
            if !allowingCueSheetReplacement, try discReplacementNeedsConsent(at: url, with: clip, encoding: encoding) {
                throw CueSheetReplacementRequiresConfirmation()
            }
            // Attaching ranges and checking disc metadata can outlast a
            // cancellation request. Check again at the publication boundary.
            try Task.checkCancellation()
            _ = try manager.replaceItemAt(url, withItemAt: staging)
        } else {
            try Task.checkCancellation()
            try manager.moveItem(at: staging, to: url)
        }
        return WrittenFormat(sampleRate: clip.sampleRate, channels: clip.channelCount, frames: clip.frameCount,
                             cues: writtenCues, identity: identity,
                             speakers: clip.channelCount > 2 ? StereoDownmix.labels(clip) : nil,
                             broadcastReference: tags["bext"] == nil ? nil : clip.sourceFormat?.broadcastReference,
                             xmlReference: tags["iXML"] == nil ? nil : clip.sourceFormat?.xmlReference)
    }

    static func inferredEncoding(_ url: URL, clip: AudioClip) throws -> AudioEncoding {
        switch url.pathExtension.lowercased() {
        case "wav", "wave": .wave
        case "aif", "aiff", "aifc": .aiff
        case "flac": .flac
        case "mp3": .mp3
        case "m4a", "mp4": clip.sourceFormat?.formatID == kAudioFormatAppleLossless ? .alac : .aac
        case "opus": .opus
        case "ogg", "oga": clip.sourceFormat?.formatID == kAudioFormatOpus ? .opus : .vorbis
        default: throw AudioEditError.unsupportedEncoding(url.pathExtension)
        }
    }

    private static func writeCoreAudio(_ clip: AudioClip, to url: URL, settings options: EncoderSettings, dither: Bool) throws {
        let encoding = options.encoding
        var settings: [String: Any] = [AVSampleRateKey: clip.sampleRate, AVNumberOfChannelsKey: clip.channelCount]
        if let layout = clip.sourceFormat?.channelLayout { settings[AVChannelLayoutKey] = layout }
        let depth = options.integerDepth(for: clip)
        switch encoding {
        case .wave, .aiff:
            throw AudioEditError.invalidFormat
        case .aac:
            settings[AVFormatIDKey] = options.sourceAACFormatID ?? kAudioFormatMPEG4AAC
            settings[AVEncoderAudioQualityKey] = options.aacQuality
            if options.bitrate > 0 { settings[AVEncoderBitRateKey] = options.bitrate }
        case .alac:
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            settings[AVEncoderBitDepthHintKey] = depth
        case .opus, .vorbis, .mp3, .flac:
            throw AudioEditError.unsupportedEncoding(encoding.rawValue)
        }
        let lossless = encoding == .alac
        let output = try AVAudioFile(forWriting: url, settings: settings, commonFormat: lossless ? .pcmFormatInt32 : .pcmFormatFloat32, interleaved: true)
        defer { output.close() }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 8_192) else {
            throw AudioEditError.invalidFormat
        }
        var quantizer = PCMQuantizer(bits: depth, dither: dither)
        for start in stride(from: 0, to: clip.frameCount, by: 8_192) {
            try Task.checkCancellation()
            let range = start..<min(start + 8_192, clip.frameCount)
            buffer.frameLength = AVAudioFrameCount(range.count)
            let values = clip.interleaved(range)
            let destination = buffer.mutableAudioBufferList.pointee.mBuffers.mData!
            if lossless {
                let pcm = destination.assumingMemoryBound(to: Int32.self)
                for i in values.indices {
                    pcm[i] = Int32(quantizer.quantize(values[i]) << (32 - depth))
                }
            } else {
                let pcm = destination.assumingMemoryBound(to: Float.self)
                for i in values.indices { pcm[i] = Float(values[i]) }
            }
            try output.write(from: buffer)
        }
    }

    private static func metadata(of url: URL) -> [String: String] {
        var id: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &id) == noErr, let id else { return [:] }
        defer { AudioFileClose(id) }
        var info: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout.size(ofValue: info))
        guard AudioFileGetProperty(id, kAudioFilePropertyInfoDictionary, &size, &info) == noErr else { return [:] }
        return info?.takeRetainedValue() as? [String: String] ?? [:]
    }

    private static func writeMetadata(_ metadata: [String: String], to url: URL) throws {
        var id: AudioFileID?
        let open = AudioFileOpenURL(url as CFURL, .readWritePermission, 0, &id)
        guard open == noErr, let id else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(open)) }
        defer { AudioFileClose(id) }
        var size: UInt32 = 0
        var writable: UInt32 = 0
        guard AudioFileGetPropertyInfo(id, kAudioFilePropertyInfoDictionary, &size, &writable) == noErr, writable != 0 else { return }
        var dictionary = metadata as CFDictionary
        let status = withUnsafePointer(to: &dictionary) {
            AudioFileSetProperty(id, kAudioFilePropertyInfoDictionary, UInt32(MemoryLayout<CFDictionary>.size), $0)
        }
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
