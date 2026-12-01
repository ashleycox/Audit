import Foundation
import ImageIO
import UniformTypeIdentifiers

struct EmbeddedSoundInfo: Codable, Sendable, Equatable {
    static let fields = [("TITLE", "Title"), ("ARTIST", "Artist"), ("ALBUM", "Album"), ("ALBUMARTIST", "Album artist"),
                         ("COMPOSER", "Composer"), ("GENRE", "Genre"), ("DATE", "Date"), ("TRACKNUMBER", "Track number"),
                         ("DISCNUMBER", "Disc number"), ("COPYRIGHT", "Copyright"), ("COMMENT", "Comment")]
    struct Values: Codable, Equatable, Sendable {
        var text: [String: [String]] = [:]
        var artwork: Data?
        var mime: String?
        var changeArtwork: Bool?
    }
    var values = Values()
    var changedFields = Set<String>()
    var artworkChanged = false

    mutating func update(_ new: Values) {
        for (key, _) in Self.fields where new.text[key] != values.text[key] { changedFields.insert(key) }
        if new.artwork != values.artwork { artworkChanged = true }
        values = new
    }

    private typealias Read = @convention(c) (UnsafePointer<CChar>) -> UnsafeMutableRawPointer?
    private typealias Write = @convention(c) (UnsafePointer<CChar>, UnsafeRawPointer?, Int) -> Int32

    static func read(_ url: URL) throws -> Self? {
        guard ["wav", "wave", "aiff", "aif", "aifc", "flac", "mp3", "m4a", "mp4", "ogg", "oga", "opus"].contains(url.pathExtension.lowercased()) else { return nil }
        let library = try BundledCodec("libAUditTags.dylib")
        defer { withExtendedLifetime(library) {} }
        let read = try library.function("audio_tags_read", Read.self)
        guard let ptr = read(url.path) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeRetainedValue() as Data
        return try Self(values: PropertyListDecoder().decode(Values.self, from: data))
    }

    /// Apply only explicitly edited items to same-container exports, retaining
    /// unrelated private tags, multiple artist values and other artwork.
    func write(to url: URL, transferring: Bool) throws {
        let keys = transferring ? Set(values.text.keys).union(changedFields) : changedFields
        let changeArt = artworkChanged || (transferring && values.artwork != nil)
        // | changeArt|Skip tag I/O when there is no field or artwork change to publish.
        guard !keys.isEmpty || changeArt else { return }
        let patch = Values(text: Dictionary(uniqueKeysWithValues: keys.map { ($0, values.text[$0] ?? []) }),
                           artwork: changeArt ? values.artwork : nil, mime: changeArt ? values.mime : nil, changeArtwork: changeArt)
        let input = try PropertyListEncoder().encode(patch)
        let library = try BundledCodec("libAUditTags.dylib")
        defer { withExtendedLifetime(library) {} }
        let write = try library.function("audio_tags_write", Write.self)
        let status = input.withUnsafeBytes { write(url.path, $0.baseAddress, $0.count) }
        guard status == 0, let saved = try Self.read(url),
              keys.allSatisfy({ (saved.values.text[$0] ?? []) == (patch.text[$0] ?? []) }),
              !changeArt || saved.values.artwork == patch.artwork else {
            throw ToolFailure.problem("The \(url.pathExtension.uppercased()) file could not store the requested text or cover artwork.")
        }
    }

    static func removeArtwork(from url: URL) throws {
        typealias Remove = @convention(c) (UnsafePointer<CChar>) -> Int32
        let library = try BundledCodec("libAUditTags.dylib")
        defer { withExtendedLifetime(library) {} }
        let remove = try library.function("audio_tags_remove_artwork", Remove.self)
        guard remove(url.path) == 0 else { throw ToolFailure.problem("The cover artwork could not be removed from the export.") }
    }

    @concurrent static func artwork(from url: URL) async throws -> (Data, String) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let length = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, (1...16_777_216).contains(length) else {
            throw ToolFailure.problem("Choose a PNG or JPEG cover image up to 16 MiB.")
        }
        let data = try Data(contentsOf: url)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let raw = CGImageSourceGetType(source), let type = UTType(raw as String),
              type == .png || type == .jpeg, CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let mime = type.preferredMIMEType else { throw ToolFailure.problem("Choose a complete PNG or JPEG image.") }
        return (data, mime)
    }
}
