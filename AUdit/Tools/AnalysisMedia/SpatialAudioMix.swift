import Accelerate
import AVFoundation
import Cinematic
import CoreMedia
import Foundation

enum SpatialMixStyle: String, CaseIterable, Sendable {
    case cinematic = "Cinematic", studio = "Studio", inFrame = "In Frame"

    var rendering: CNSpatialAudioRenderingStyle {
        switch self { case .cinematic: .cinematic; case .studio: .studio; case .inFrame: .inFrame }
    }
    var speech: CNSpatialAudioRenderingStyle {
        switch self { case .cinematic: .cinematicForegroundStem; case .studio: .studioForegroundStem; case .inFrame: .inFrameForegroundStem }
    }
    var ambience: CNSpatialAudioRenderingStyle {
        switch self { case .cinematic: .cinematicBackgroundStem; case .studio: .studioBackgroundStem; case .inFrame: .inFrameBackgroundStem }
    }
}

enum SpatialMixPart: String, CaseIterable, Sendable {
    case original = "Original", enhanced = "Adjusted Mix", removed = "Removed Audio", speech = "Foreground Speech", ambience = "Background Ambience"
}

enum SpatialAudioMix {
    static var isSupported: Bool { CNAssetSpatialAudioInfo.isSupported }

    @concurrent static func render(_ url: URL, style: SpatialMixStyle, intensity: Double, part: SpatialMixPart) async throws -> AudioClip {
        guard (0...1).contains(intensity) else { throw AudioEditError.invalidParameter }
        guard isSupported else { throw ToolFailure.problem("This Mac does not support Spatial Audio Mix.") }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        // A supported OS and machine still require a compatible source asset. Check the asset
        // before choosing a render mode.
        guard await CNAssetSpatialAudioInfo.assetContainsSpatialAudio(asset: asset) else {
            throw ToolFailure.problem("Choose a recording with a spatial audio track and Apple Audio Mix metadata.")
        }
        let info = try await CNAssetSpatialAudioInfo(asset: asset)
        return try await render(style: style, intensity: Float(intensity), part: part) { rendering, amount in
            let mix = info.audioMix(effectIntensity: amount, renderingStyle: rendering)
            return try await decode(asset, tracks: [info.defaultSpatialAudioTrack],
                                    settings: info.assetReaderOutputSettings(for: .stereo), mix: mix)
        }
    }

    /// Only the source knows how to construct its mix. Keep the choice of stem
    /// and the two passes for removed audio independent of the capture format.
    static func render(style: SpatialMixStyle, intensity: Float, part: SpatialMixPart,
                       decode: (CNSpatialAudioRenderingStyle, Float) async throws -> AudioClip) async throws -> AudioClip {
        switch part {
        case .original: return try await decode(.standard, 0)
        case .enhanced: return try await decode(style.rendering, intensity)
        case .speech: return try await decode(style.speech, 1)
        case .ambience: return try await decode(style.ambience, 1)
        case .removed:
            let original = try await decode(.standard, 0)
            let mixed = try await decode(style.rendering, intensity)
            return try difference(original: original, mixed: mixed)
        }
    }

    static func validateExport(source: URL, destination: URL) throws {
        let input = source.resolvingSymlinksInPath().standardizedFileURL
        let output = destination.resolvingSymlinksInPath().standardizedFileURL
        let sourceID = try? input.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let destinationID = try? output.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        guard input != output, !(sourceID?.isEqual(destinationID) ?? false) else {
            throw ToolFailure.problem("Choose a different destination to preserve the spatial recording and its Audio Mix metadata.")
        }
    }

    static func difference(original: AudioClip, mixed: AudioClip) throws -> AudioClip {
        guard original.frameCount == mixed.frameCount, original.channelCount == mixed.channelCount,
              original.sampleRate == mixed.sampleRate else { throw AudioEditError.incompatibleFormat }
        let spool = try AudioSpool(sampleRate: original.sampleRate, channels: original.channelCount)
        for start in stride(from: 0, to: original.frameCount, by: 8192) {
            try Task.checkCancellation()
            let range = start..<(start + min(8192, original.frameCount - start))
            try spool.append(vDSP.subtract(original.interleaved(range), mixed.interleaved(range)))
        }
        return try spool.finish()
    }

    /// Read the mix as interleaved stereo PCM. Preserve any source-specific
    /// settings supplied by Cinematic alongside the common PCM requirements.
    static func decode(_ asset: AVAsset, tracks: [AVAssetTrack], settings: [String: Any],
                       mix: AVAudioMix) async throws -> AudioClip {
        try Task.checkCancellation()
        let reader = try AVAssetReader(asset: asset)
        var settings = settings
        settings[AVFormatIDKey] = kAudioFormatLinearPCM
        settings[AVLinearPCMIsFloatKey] = true
        settings[AVLinearPCMBitDepthKey] = 32
        settings[AVLinearPCMIsBigEndianKey] = false
        settings[AVLinearPCMIsNonInterleaved] = false
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
        output.audioMix = mix
        guard reader.canAdd(output) else { throw AudioEditError.invalidFormat }
        let provider = reader.outputProvider(for: output)
        try reader.start()
        defer { if reader.status == .reading { reader.cancelReading() } }

        var spool: AudioSpool?
        var sampleRate: Double?
        while let ready = try await provider.next() {
            try Task.checkCancellation()
            try ready.withUnsafeSampleBuffer { sample in
                guard let description = sample.formatDescription,
                      let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
                      stream.mFormatID == kAudioFormatLinearPCM, stream.mChannelsPerFrame == 2, stream.mBitsPerChannel == 32,
                      stream.mFormatFlags & kAudioFormatFlagIsFloat != 0, stream.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
                      stream.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0,
                      sampleRate == nil || sampleRate == stream.mSampleRate else { throw AudioEditError.invalidFormat }
                if spool == nil { spool = try AudioSpool(sampleRate: stream.mSampleRate, channels: 2); sampleRate = stream.mSampleRate }
                let count = sample.numSamples
                guard count >= 0, count <= Int.max / 8 else { throw AudioEditError.invalidFormat }
                if count == 0 { return }
                try sample.withAudioBufferList(flags: .audioBufferListAssure16ByteAlignment) { buffers, _ in
                    guard buffers.count == 1, let buffer = buffers.first, Int(buffer.mDataByteSize) == count * 8,
                          let data = buffer.mData, let spool else { throw AudioEditError.unreadableAudio }
                    let samples = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count * 2)
                    try spool.append(vDSP.floatToDouble(samples))
                }
            }
        }
        try Task.checkCancellation()
        if let error = reader.error { throw error }
        guard reader.status == .completed, let spool else { throw AudioEditError.unreadableAudio }
        let clip = try spool.finish()
        guard clip.frameCount > 0 else { throw AudioEditError.unreadableAudio }
        return clip
    }

    static func alignedProject(original: AudioClip, speech: AudioClip, ambience: AudioClip) throws -> TimelineProject {
        var project = TimelineProject(sampleRate: original.sampleRate)
        for (name, clip) in [(SpatialMixPart.original.rawValue, original), (SpatialMixPart.speech.rawValue, speech), (SpatialMixPart.ambience.rawValue, ambience)] {
            guard clip.sampleRate == original.sampleRate, clip.channelCount == 2, clip.frameCount == original.frameCount,
                  clip.frameCount > 0 else { throw AudioEditError.incompatibleFormat }
            let asset = UUID()
            project.assets[asset] = clip
            let region = TimelineRegion(asset: asset, name: name, start: 0, source: 0..<clip.frameCount)
            project.tracks.append(TimelineTrack(name: name, regions: [region], muted: name == SpatialMixPart.original.rawValue, format: .stereo))
        }
        try project.validate()
        return project
    }
}
