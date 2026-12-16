import Darwin
import Foundation

/// Private, versioned app data. Both sessions and clipboard slots publish
/// only after their media and manifest have passed a read-back check.
enum LocalAudioPackage {
    /// Keep a package's index self-contained. A path in a damaged package
    /// can be a symbolic link or a pipe. Open without following it or
    /// waiting for a writer and verify that the entire revision was read.
    static func readManifest(at url: URL) throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        guard let revision = SaveDestination.Revision(descriptor: descriptor), revision.bytes > 0,
              let data = try file.readToEnd(), data.count == revision.bytes,
              SaveDestination.Revision(at: url) == revision else { throw CocoaError(.fileReadCorruptFile) }
        return data
    }

    static func publish(at destination: URL, prepare: (URL) throws -> Void) throws {
        let files = FileManager.default
        let folder = destination.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = try SaveDestination(destination, packageManifest: "Index.plist")
        // An interrupted export or a process exit cannot run defer. Keep
        // unfinished sessions out of the permanent session/clipboard tree.
        let temporary = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: temporary) }
        let staging = temporary.appending(path: "Contents", directoryHint: .isDirectory)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try prepare(staging)
        try target.publish(staging)
    }

    static func write(_ audio: AudioClip, to url: URL) throws {
        try TimelinePCM.write(audio, to: url)
        _ = try TimelinePCM.verify(url, against: audio)
    }

    static func save<Value: Codable>(_ value: Value, in package: URL) throws {
        try PropertyListEncoder().encode(value).write(to: package.appending(path: "Index.plist"), options: .atomic)
        _ = try load(Value.self, in: package)
    }

    static func load<Value: Decodable>(_ type: Value.Type, in package: URL) throws -> Value {
        try PropertyListDecoder().decode(type, from: readManifest(at: package.appending(path: "Index.plist")))
    }
}
