import Foundation

struct DeliverySpecification: Codable, Equatable, Sendable {
    var sampleRate: Int?
    var channels: Int?
    var loudnessTarget: Double?
    var loudnessTolerance = 1.0
    var maximumTruePeak: Double?

    var isValid: Bool {
        (sampleRate.map { (1...768_000).contains($0) } ?? true)
            && (channels.map { (1...Int(UInt16.max)).contains($0) } ?? true)
            && (loudnessTarget.map { (-70...0).contains($0) } ?? true)
            && (0...20).contains(loudnessTolerance)
            && (maximumTruePeak.map { (-70...12).contains($0) } ?? true)
    }

    static func saved(for format: AudioEncoding, in defaults: UserDefaults) -> Self {
        // Treat absent, obsolete or invalid values as a default specification so old preferences
        // cannot block verification.
        guard let data = defaults.data(forKey: key(format)),
              let value = try? JSONDecoder().decode(Self.self, from: data), value.isValid else { return .init() }
        return value
    }

    func save(for format: AudioEncoding, in defaults: UserDefaults) {
        guard isValid, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key(format))
    }

    private static func key(_ format: AudioEncoding) -> String { "export.deliverySpecification." + format.rawValue }
}
