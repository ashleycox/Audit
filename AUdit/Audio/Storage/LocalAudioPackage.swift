import Foundation

/// Private, versioned app data. Both sessions and clipboard slots publish
/// only after their media and manifest have passed a read-back check.
enum LocalAudioPackage {
    static func publish(at destination: URL, prepare: (URL) throws -> Void) throws {
        let files = FileManager.default
        let folder = destination.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staging = folder.appending(path: "." + UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: staging) }
        try prepare(staging)
        try Task.checkCancellation()
        if files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: staging, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: staging, to: destination)
        }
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
        try PropertyListDecoder().decode(type, from: Data(contentsOf: package.appending(path: "Index.plist")))
    }
}
