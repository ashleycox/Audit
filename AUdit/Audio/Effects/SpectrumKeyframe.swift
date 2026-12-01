import Foundation

struct SpectrumKeyframe: Sendable {
    var position: Double
    var curve: EffectCurve

    static func read(_ values: [String: Double]) throws -> [Self] {
        let first = try EffectEnvelope.spectrum.read(values)
        // Expand the one-curve representation into matching endpoint curves. This keeps
        // interpolation uniform for both older and animated presets.
        guard let count = values["keyframe.count"] else { return [Self(position: 0, curve: first), Self(position: 100, curve: first)] }
        guard let n = Int(exactly: count), n >= 2, n <= values.count else { throw AudioEditError.invalidParameter }
        var result = [Self(position: 0, curve: first)]
        for i in 1..<n {
            let prefix = "keyframe.\(i)."
            guard let time = values[prefix + "time"], time > result[i - 1].position, time <= 100, values[prefix + "count"] != nil else {
                throw AudioEditError.invalidParameter
            }
            result.append(try Self(position: time, curve: EffectEnvelope.spectrum.read(values, prefix: prefix)))
        }
        guard result.last?.position == 100 else { throw AudioEditError.invalidParameter }
        return result
    }

    static func write(_ frames: [Self], to values: inout [String: Double]) {
        values = values.filter { !$0.key.hasPrefix("keyframe.") && !$0.key.hasPrefix("curve.") }
        values["keyframe.count"] = Double(frames.count)
        for (i, frame) in frames.enumerated() {
            let prefix = i == 0 ? "curve." : "keyframe.\(i)."
            if i > 0 { values[prefix + "time"] = frame.position }
            values[prefix + "count"] = Double(frame.curve.points.count)
            for (j, point) in frame.curve.points.enumerated() {
                values[prefix + "\(j).x"] = point.x
                values[prefix + "\(j).y"] = point.y
            }
        }
    }
}
