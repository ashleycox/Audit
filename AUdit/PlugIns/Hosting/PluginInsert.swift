import AVFAudio
import Foundation

struct PluginDescriptor: Codable, Hashable, Identifiable, Sendable {
    var name: String
    var manufacturer: String
    var type: UInt32 = 0
    var subtype: UInt32 = 0
    var vendor: UInt32 = 0
    var vstPath: String?
    var vstClass: String?
    // A VST3 bundle can contain multiple effect classes, so include both the bundle path and class
    // ID. Audio Units identify components by their registered type, subtype, and manufacturer.
    var id: String { vstPath.map { $0 + ":" + (vstClass ?? "") } ?? "\(type).\(subtype).\(vendor)" }
    var formatName: String { vstPath == nil ? "Audio Unit" : "VST3" }
    var component: AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: subtype, componentManufacturer: vendor,
                                  componentFlags: 0, componentFlagsMask: 0)
    }
}

struct PluginInsert: Codable, Sendable, Hashable, Identifiable {
    var id = UUID()
    var descriptor: PluginDescriptor
    var channelTarget: StereoEditTarget?
    var bypassed = false
    var state: Data?
    var parameters: [String: Double] = [:]
}

enum PluginError: LocalizedError {
    case unavailable(String), failed(String)
    var errorDescription: String? {
        switch self {
        case .unavailable(let name): "The plug-in “\(name)” is unavailable."
        case .failed(let message): message
        }
    }
}

enum PluginCatalog {
    /// macOS ships these Audio Units. Both the live graph and the offline renderer instantiate
    /// the same component and restore the same parameters.
    static let builtInEffects: [PluginDescriptor] = [
        ("High-pass Filter", kAudioUnitSubType_HighPassFilter),
        ("Low-pass Filter", kAudioUnitSubType_LowPassFilter),
        ("Parametric EQ", kAudioUnitSubType_ParametricEQ),
        ("Dynamics Processor", kAudioUnitSubType_DynamicsProcessor),
        ("Delay", kAudioUnitSubType_Delay),
        ("Reverb", kAudioUnitSubType_MatrixReverb)
    ].map { name, subtype in
        PluginDescriptor(name: name, manufacturer: "Apple", type: kAudioUnitType_Effect,
                         subtype: subtype, vendor: kAudioUnitManufacturer_Apple)
    }

    @concurrent static func discover() async throws -> [PluginDescriptor] {
        let manager = AVAudioUnitComponentManager.shared()
        var result = [PluginDescriptor]()
        for kind in [kAudioUnitType_Effect, kAudioUnitType_MusicEffect] {
            let desc = AudioComponentDescription(componentType: kind, componentSubType: 0, componentManufacturer: 0,
                                                 componentFlags: 0, componentFlagsMask: 0)
            result += manager.components(matching: desc).compactMap {
                let c = $0.audioComponentDescription
                guard !LiveVSTAudioUnit.isMonitorComponent(c) else { return nil }
                return PluginDescriptor(name: $0.name, manufacturer: $0.manufacturerName,
                                        type: c.componentType, subtype: c.componentSubType, vendor: c.componentManufacturer)
            }
        }
        for item in try await PluginFolders.shared.candidates() {
            try Task.checkCancellation()
            if let data = try? await VSTWorker.run(["scan", item.path], timeout: .seconds(8)),
               let classes = try? JSONDecoder().decode([VSTWorker.Entry].self, from: data) {
                result += classes.map { PluginDescriptor(name: $0.name, manufacturer: $0.vendor, vstPath: item.path, vstClass: $0.id) }
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
