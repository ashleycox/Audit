import Darwin
import Foundation

enum WaveformRangeMetadata {
    private static let attribute = "com.tbmw.audit.named-ranges"
    private static let maximumBytes = 1_048_576

    private struct StoredRanges: Codable {
        var version = 1
        let sampleRate: Double
        let ranges: [TimelineNamedRange]
    }

    static func read(from url: URL, audio: AudioClip) -> [TimelineNamedRange] {
        let count = size(at: url)
        // The extended attribute is optional and external to the audio container. Bound the
        // allocation before reading it.
        guard (1...maximumBytes).contains(count) else { return [] }
        var data = Data(count: count)
        let read = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return data.withUnsafeMutableBytes { bytes in
                getxattr(path, attribute, bytes.baseAddress, bytes.count, 0, 0)
            }
        }
        guard read == count, let stored = try? PropertyListDecoder().decode(StoredRanges.self, from: data),
              stored.version == 1, stored.sampleRate.isFinite, stored.sampleRate > 0,
              Set(stored.ranges.map(\.id)).count == stored.ranges.count else { return [] }
        func convert(_ frame: Int) -> Int {
            if stored.sampleRate == audio.sampleRate { return min(frame, audio.frameCount) }
            let output = (Double(frame) * audio.sampleRate / stored.sampleRate).rounded()
            return min(audio.frameCount, Int(exactly: output) ?? audio.frameCount)
        }
        return stored.ranges.compactMap { $0.withFrames(convert($0.frames.lowerBound)..<convert($0.frames.upperBound)) }
    }

    static func write(_ audio: AudioClip, to staged: URL, replacing destination: URL) throws {
        // An empty list replaces a previous list when the last range has been deleted.
        // Write a replacement attribute even when all ranges were deleted if the old file or staged
        // file has one.
        guard !audio.namedRanges.isEmpty || size(at: staged) > 0 || size(at: destination) > 0 else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(StoredRanges(sampleRate: audio.sampleRate, ranges: audio.namedRanges))
        guard data.count <= maximumBytes else { throw ToolFailure.problem("This sound has too much named range data to save.") }
        let written = staged.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return data.withUnsafeBytes { bytes in
                setxattr(path, attribute, bytes.baseAddress, bytes.count, 0, 0) == 0
            }
        }
        guard written else { throw ToolFailure.problem("The destination cannot store the sound’s named ranges. Choose a local volume that supports extended attributes.") }
    }

    private static func size(at url: URL) -> Int {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 }
            return getxattr(path, attribute, nil, 0, 0, 0)
        }
    }
}
