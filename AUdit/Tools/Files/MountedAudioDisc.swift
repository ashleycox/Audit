import Darwin
import Foundation

enum MountedAudioDisc {
    @concurrent static func volumes() async throws -> [URL] {
        let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeLocalizedNameKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
        return volumes.filter { volume in
            // Limit detection to local filesystems, then inspect the mount type to identify audio
            // discs.
            guard (try? volume.resourceValues(forKeys: keys).volumeIsLocal) == true else { return false }
            var attributes = statfs()
            guard volume.withUnsafeFileSystemRepresentation({ statfs($0!, &attributes) }) == 0 else { return false }
            return withUnsafeBytes(of: attributes.f_fstypename) { raw in
                String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self) == "cddafs"
            }
        }
    }
}
