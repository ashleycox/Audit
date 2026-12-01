import AppKit
import AudioToolbox
import Testing
@testable import AUdit

struct ProjectMediaPersistenceTests {
    private func writeRaw(_ bytes: Data, to url: URL, type: AudioFileTypeID, bits: Int, floating: Bool,
                          bigEndian: Bool = false) throws {
        let stride = UInt32(bits / 8 * 2)
        var format = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsPacked | (floating ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger) |
                (bigEndian ? kAudioFormatFlagIsBigEndian : 0),
            mBytesPerPacket: stride, mFramesPerPacket: 1, mBytesPerFrame: stride, mChannelsPerFrame: 2,
            mBitsPerChannel: UInt32(bits), mReserved: 0)
        var opened: AudioFileID?
        try TimelinePCM.check(AudioFileCreateWithURL(url as CFURL, type, &format, .eraseFile, &opened))
        let file = try #require(opened)
        defer { AudioFileClose(file) }
        var packets = UInt32(bytes.count) / stride
        try bytes.withUnsafeBytes { raw in
            try TimelinePCM.check(AudioFileWritePackets(file, false, UInt32(raw.count), nil, 0, &packets, raw.baseAddress!))
        }
        #expect(Int(packets * stride) == bytes.count)
    }

    @Test(arguments: [(8, false), (16, false), (24, false), (32, false), (32, true), (64, true)], [false, true])
    func savingPackedSliceRetainsSourceWordsInEitherByteOrder(encoding: (bits: Int, floating: Bool), bigEndian: Bool) throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appending(path: "Original.caf"), destination = directory.appending(path: "Slice.caf")
        // Calculate the stereo frame width from its packed encoding, then compare the byte slice directly.
        // Comparing decoded values alone could conceal changes to low bits or byte layout.
        let stride = encoding.bits / 8 * 2
        let raw = Data((0..<(5 * stride)).map { UInt8(truncatingIfNeeded: $0 * 131 + 11) })
        try writeRaw(raw, to: original, type: kAudioFileCAFType, bits: encoding.bits, floating: encoding.floating, bigEndian: bigEndian)
        let source = try AudioFiles.read(original).sliced(1..<4)
        try TimelinePCM.write(source, to: destination)
        #expect(try TimelinePCM.verify(destination, against: source) == 3 * stride)
        let result = try AudioFiles.read(destination)
        #expect(result.packedSamples?.bytes == raw[stride..<(4 * stride)])
        #expect(result.interleaved(0..<3).map(\.bitPattern) == source.interleaved(0..<3).map(\.bitPattern))
    }

    private func project(samples: [Double]) throws -> (TimelineProject, UUID) {
        let audio = try samples.withUnsafeBytes { data in
            try AudioClip(stored: Data(data), frames: samples.count / 2, rate: 48_000, channels: 2)
        }
        let id = UUID()
        let region = TimelineRegion(asset: id, name: "Stereo", start: 0, source: 0..<audio.frameCount)
        return (TimelineProject(tracks: [TimelineTrack(name: "Track", regions: [region])], assets: [id: audio]), id)
    }

    @Test func archiveRoundTripPreservesEveryFloat64SampleBit() throws {
        let samples: [Double] = [(0.5).nextUp, (-0.5).nextDown, Double.leastNonzeroMagnitude, -0.0,
                                 Double(Int32.max) / 2_147_483_648, -1.0000000000000002,
                                 Double(bitPattern: 0x7ff8000000000011), Double(bitPattern: 0xfff0000000000001)]
        var (project, asset) = try self.project(samples: samples)
        project.assets[asset]?.sourceFormat = .init(fileExtension: "wav", formatID: kAudioFormatLinearPCM, bits: 16,
                                                    floatingPoint: false, metadata: [:])
        let destination = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        let written = try TimelineArchive.write(project, to: destination)
        #expect(written.encodedBytes == samples.count * 8)
        let reopened = try #require(TimelineArchive.read(from: destination).assets[asset])
        #expect(reopened.interleaved(0..<reopened.frameCount).map(\.bitPattern) == samples.map(\.bitPattern))
    }

    @Test(arguments: [71, 70_001])
    func firstSaveKeepsTheSourcePCMWidthAndExactSamples(frames: Int) throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appending(path: "Stereo.wav"), package = directory.appending(path: "Project")
        let words = (0..<(frames * 2)).map { Int16(truncatingIfNeeded: $0 * 1019) }
        try writeRaw(words.withUnsafeBytes { Data($0) }, to: source, type: kAudioFileWAVEType, bits: 16, floating: false)
        var audio = try AudioFiles.read(source)
        audio.sourceFormat?.bits = 64
        let id = UUID()
        let region = TimelineRegion(asset: id, name: "Import", start: 0, source: 0..<frames)
        let project = TimelineProject(tracks: [TimelineTrack(name: "Track", regions: [region])], assets: [id: audio])
        let written = try TimelineArchive.write(project, to: package)
        #expect(written.encodedBytes == frames * 2 * 2)
        let loaded = try #require(TimelineArchive.read(from: package).assets[id])
        #expect(loaded.sourceFormat?.bits == 16)
        #expect(loaded.interleaved(0..<frames) == words.map { Double($0) / 32_768 })
    }

    @Test func renamingAReopenedLegacyFloat32ArchivePreservesItsOriginalFile() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (initial, id) = try project(samples: [0, 0, 0, 0])
        try TimelineArchive.write(initial, to: directory)
        let source = directory.appending(path: "Media").appending(path: id.uuidString + ".caf")
        let words: [UInt32] = [0x80000000, 0x7fc12345, 0xff800003, 0x00000001]
        try writeRaw(words.withUnsafeBytes { Data($0) }, to: source, type: kAudioFileCAFType, bits: 32, floating: true)
        let original = try Data(contentsOf: source)
        var legacy = try TimelineArchive.read(from: directory)
        #expect(legacy.assets[id]?.sourceFormat?.bits == 32)
        legacy.tracks[0].name = "Renamed"
        let written = try TimelineArchive.write(legacy, to: directory)
        #expect(written.encodedBytes == 0 && written.copiedBytes + written.clonedBytes == words.count * 4)
        if try directory.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning == true {
            #expect(written.clonedBytes == words.count * 4)
        }
        #expect(try Data(contentsOf: source) == original)
        let reopened = try TimelineArchive.read(from: directory)
        #expect(reopened.tracks[0].name == "Renamed")
        #expect(reopened.assets[id]?.interleaved(0..<2).map(\.bitPattern) == legacy.assets[id]?.interleaved(0..<2).map(\.bitPattern))
    }

    @Test(arguments: [true, false])
    func renameAndSaveAsReuseUnchangedMediaAfterPackageMoves(allowCloning: Bool) throws {
        let samples: [Double] = [(0.25).nextUp, (-0.25).nextDown]
        let (project, asset) = try self.project(samples: samples)
        let temporary = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let opened = temporary.appending(path: "Original"), moved = temporary.appending(path: "Relocated")
        try TimelineArchive.write(project, to: opened)
        var loaded = try TimelineArchive.read(from: opened)
        // Relocate the package after opening it and then rename a track. The next save must reuse unchanged
        // media held by the open document even though the original package path has moved.
        try FileManager.default.moveItem(at: opened, to: moved)
        loaded.tracks[0].name = "Renamed"
        let destination = temporary.appending(path: "Copy")
        let result = try TimelineArchive.write(loaded, to: destination, allowCloning: allowCloning)
        #expect(result.encodedBytes == 0)
        #expect(result.copiedBytes + result.clonedBytes == samples.count * 8)
        if allowCloning, try temporary.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning == true {
            #expect(result.clonedBytes == samples.count * 8)
        } else { #expect(result.copiedBytes == samples.count * 8) }
        try FileManager.default.removeItem(at: moved)
        let copy = try TimelineArchive.read(from: destination)
        #expect(copy.tracks[0].name == "Renamed")
        #expect(copy.assets[asset]?.interleaved(0..<1) == samples)
    }

    @Test @MainActor func nativeProjectSaveAndRecoveryReuseTheArchivedAudio() async throws {
        let samples: [Double] = [(0.25).nextUp, (-0.25).nextDown]
        let (initial, asset) = try self.project(samples: samples)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "Original.auditproject")
        let document = TimelineDocument()
        defer { document.close() }
        let session = TimelineSession()
        session.load(initial)
        document.attach(session)
        func save(to destination: URL, operation: NSDocument.SaveOperationType) async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                document.save(to: destination, ofType: SoundDocument.projectType, for: operation) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
        }
        func mediaID(in package: URL) throws -> Int64? {
            try package.appending(path: "Media").appending(path: asset.uuidString + ".caf")
                .resourceValues(forKeys: [.fileContentIdentifierKey]).fileContentIdentifier
        }
        try await save(to: path, operation: .saveAsOperation)
        let cloneCapable = try folder.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning == true
        let originalID = try mediaID(in: path)
        session.updateTrack(try #require(session.project.tracks.first?.id), action: "Rename Track") { $0.name = "Renamed" }
        let saves: [(String, NSDocument.SaveOperationType)] = [("Recovery", .autosaveElsewhereOperation),
                                                              ("Original", .saveOperation), ("Copy", .saveAsOperation)]
        for (name, operation) in saves {
            let destination = folder.appending(path: name + ".auditproject")
            try await save(to: destination, operation: operation)
            let saved = try TimelineArchive.read(from: destination)
            #expect(saved.tracks[0].name == "Renamed")
            #expect(saved.assets[asset]?.interleaved(0..<1) == samples)
            if cloneCapable {
                #expect(originalID != nil)
                #expect(try mediaID(in: destination) == originalID)
            }
        }
    }

    @Test func replacingSamplesUnderAnExistingAssetIDWritesTheReplacement() throws {
        let (initial, asset) = try self.project(samples: [0.1, 0.2])
        let destination = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        try TimelineArchive.write(initial, to: destination)
        var updated = initial
        let (other, otherID) = try self.project(samples: [0.3, 0.4])
        updated.assets[asset] = other.assets[otherID]
        let write = try TimelineArchive.write(updated, to: destination)
        #expect(write.encodedBytes == 16)
        #expect(try TimelineArchive.read(from: destination).assets[asset]?.interleaved(0..<1) == [0.3, 0.4])
    }

    @Test func externallyReplacedMediaCannotBeSubstitutedOnTheNextSave() throws {
        let samples: [Double] = [(0.5).nextUp, (-0.5).nextDown]
        let (initial, asset) = try self.project(samples: samples)
        let destination = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: destination) }
        try TimelineArchive.write(initial, to: destination)
        let path = destination.appending(path: "Media").appending(path: asset.uuidString + ".caf")
        try Data(repeating: 0, count: 200).write(to: path, options: .atomic)
        let write = try TimelineArchive.write(initial, to: destination)
        #expect(write.encodedBytes == 16)
        #expect(try TimelineArchive.read(from: destination).assets[asset]?.interleaved(0..<1) == samples)
    }

    @Test @MainActor func commitReleasesUnreachableMediaAndUndoRestoresIt() throws {
        var (project, asset) = try self.project(samples: [0.125, 0.25])
        let nestedID = UUID(), unusedID = UUID()
        project.assets[nestedID] = project.assets[asset]
        project.assets[unusedID] = project.assets[asset]
        let region = TimelineRegion(asset: nestedID, name: "Nested", start: 0, source: 0..<1)
        let inner = TimelineTrack(name: "Original", regions: [region])
        project.tracks[0].combinedSources = [CombinedSource(index: 0, track: inner)]
        let session = TimelineSession()
        session.load(project)
        let undo = UndoManager()
        session.undoManager = undo
        var changed = project
        changed.tracks[0].regions = []
        undo.beginUndoGrouping()
        #expect(session.commit(changed, action: "Clear"))
        undo.endUndoGrouping()
        #expect(Set(session.project.assets.keys) == [nestedID])
        undo.undo()
        #expect(Set(session.project.assets.keys) == [asset, nestedID])
        #expect(session.project.assets[asset]?.interleaved(0..<1) == [0.125, 0.25])
    }
}
