import Accelerate
import Foundation

struct TrackPan: Sendable {
    let left: Float
    let right: Float
    let rightToLeft: Float
    let leftToRight: Float

    init(gainDB: Double, pan: Double, stereo: Bool) {
        let gain = Float(pow(10, gainDB / 20))
        let towardRight = max(0, Float(pan)), towardLeft = max(0, Float(-pan))
        let leftSum: Float = stereo ? 1 + towardLeft : 1
        let rightSum: Float = stereo ? 1 + towardRight : 1
        left = gain * (1 - towardRight) / leftSum
        right = gain * (1 - towardLeft) / rightSum
        rightToLeft = stereo ? gain * towardLeft / leftSum : 0
        leftToRight = stereo ? gain * towardRight / rightSum : 0
    }

    func mix(_ input: [[Float]], into output: inout [[Float]], adding: Bool = true,
             measure: ((Int, [Float]) -> Void)? = nil) {
        let n = vDSP_Length(input[0].count)
        guard n > 0 else { return }
        for side in 0..<2 {
            var scale = side == 0 ? left : right
            var cross = side == 0 ? rightToLeft : leftToRight
            var channel = input[side]
            if scale != 1 {
                channel.withUnsafeMutableBufferPointer { vDSP_vsmul($0.baseAddress!, 1, &scale, $0.baseAddress!, 1, n) }
            }
            // When panning requires crossfeed, apply the opposite-channel weights to the same input
            // frame before storing the result.
            if cross != 0 {
                channel.withUnsafeMutableBufferPointer { vDSP_vsma(input[1 - side], 1, &cross, $0.baseAddress!, 1, $0.baseAddress!, 1, n) }
            }
            if adding {
                output[side].withUnsafeMutableBufferPointer { vDSP_vadd(channel, 1, $0.baseAddress!, 1, $0.baseAddress!, 1, n) }
            }
            measure?(side, channel)
        }
    }

    func apply(_ l: Float, _ r: Float) -> (Float, Float) {
        (left * l + rightToLeft * r, right * r + leftToRight * l)
    }
}
