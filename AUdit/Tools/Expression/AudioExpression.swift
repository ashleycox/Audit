import Foundation

/// Compiles once, then evaluates each sample with a fixed-size operand stack.
struct AudioExpression: Sendable {
    struct Constants: Sendable { var x = 0.0, y = 0.25, f = 440.0 }
    fileprivate enum Variable: String, Sendable { case n, N, t, T, sr, ch, x, y, f }
    fileprivate enum Function: String, Sendable {
        case sin, cos, tan, asin, acos, atan, sinh, cosh, tanh, sqrt, abs, sgn, log, ln, db, idb, exp, step, int, rand, limit
        func apply(_ v: Double) -> Double {
            switch self {
            case .sin: Foundation.sin(v)
            case .cos: Foundation.cos(v)
            case .tan: Foundation.tan(v)
            case .asin: Foundation.asin(v)
            case .acos: Foundation.acos(v)
            case .atan: Foundation.atan(v)
            case .sinh: Foundation.sinh(v)
            case .cosh: Foundation.cosh(v)
            case .tanh: Foundation.tanh(v)
            case .sqrt: Foundation.sqrt(v)
            case .abs: Swift.abs(v)
            case .sgn: v == 0 ? 0 : (v < 0 ? -1 : 1)
            case .log: log10(v)
            case .ln: Foundation.log(v)
            case .db: 20 * log10(Swift.abs(v))
            case .idb: pow(10, v / 20)
            case .exp: Foundation.exp(v)
            case .step: v < 0 ? 0 : 1
            case .int: v.rounded(.towardZero)
            case .rand: Double.random(in: 0..<1) * v
            case .limit: max(-1, min(1, v))
            }
        }
    }
    fileprivate enum Operation: Sendable {
        case number(Double), variable(Variable), function(Function), binary(Character), negate, wave(Int)
    }
    private let code: [Operation]
    let sourceIDs: Set<Int>

    init(_ expression: String) throws {
        var parser = try ExpressionParser(expression)
        try parser.compile()
        code = parser.code
        sourceIDs = Set(code.compactMap { if case .wave(let id) = $0 { id } else { nil } })
    }

    @concurrent func render(_ clip: AudioClip, constants: Constants, timeOrigin: Double = 0,
                            sources: [Int: AudioClip] = [:], destinationID: Int? = nil,
                            maximumFrames: Int? = nil) async throws -> AudioClip {
        try Task.checkCancellation()
        for id in sourceIDs where id != 0 && id != destinationID && sources[id] == nil {
            throw ToolFailure.problem("Wave source \(id) is unavailable.")
        }
        let output = try AudioSpool(sampleRate: clip.sampleRate, channels: clip.channelCount)
        var history = ExpressionSampleCache(), inputCaches = [Int: ExpressionSampleCache]()
        var stack = [Double](repeating: 0, count: code.count)
        let count = min(clip.frameCount, max(0, maximumFrames ?? clip.frameCount))
        for start in stride(from: 0, to: count, by: 4096) {
            try Task.checkCancellation()
            let end = min(start + 4096, count)
            let original = clip.interleaved(start..<end)
            var block = original
            for offset in block.indices {
                let channel = offset % clip.channelCount, frame = start + offset / clip.channelCount
                var top = 0
                for op in code {
                    switch op {
                    case .number(let value): stack[top] = value; top += 1
                    case .variable(let key):
                        let value: Double = switch key {
                        case .n: Double(frame)
                        case .N: Double(clip.frameCount)
                        case .t: timeOrigin + Double(frame) / clip.sampleRate
                        case .T: 1 / clip.sampleRate
                        case .sr: clip.sampleRate
                        case .ch: Double(channel + 1)
                        case .x: constants.x
                        case .y: constants.y
                        case .f: constants.f
                        }
                        stack[top] = value; top += 1
                    case .negate: stack[top - 1] = -stack[top - 1]
                    case .function(let fn): stack[top - 1] = fn.apply(stack[top - 1])
                    case .binary(let symbol):
                        let rhs = stack[top - 1], lhs = stack[top - 2]
                        top -= 1
                        let value: Double = switch symbol {
                        case "+": lhs + rhs
                        case "-": lhs - rhs
                        case "*": lhs * rhs
                        case "/": lhs / rhs
                        case "%": lhs.truncatingRemainder(dividingBy: rhs)
                        case "^": pow(lhs, rhs)
                        case "<": lhs < rhs ? 1 : 0
                        default: lhs > rhs ? 1 : 0
                        }
                        stack[top - 1] = value
                    // A lookup into the destination can see samples already written by this
                    // expression. Other wave IDs always read their captured source clips.
                    case .wave(let id):
                        let local = id == 0 || id == destinationID
                        guard let source = local ? clip : sources[id] else { throw AudioEditError.invalidParameter }
                        let index = stack[top - 1].rounded()
                        // Expression lookups outside the source return silence. This allows time
                        // shifts and delays to evaluate at natural clip boundaries.
                        guard index >= 0, index < Double(source.frameCount) else { stack[top - 1] = 0; continue }
                        let sourceFrame = Int(index), track = min(channel, source.channelCount - 1)
                        if local && (start..<end).contains(sourceFrame) {
                            stack[top - 1] = block[(sourceFrame - start) * clip.channelCount + channel]
                        } else if local && sourceFrame < start {
                            stack[top - 1] = try history.sample(frame: sourceFrame, channel: channel, count: start, channels: clip.channelCount,
                                                               read: output.readFrames)
                        } else {
                            stack[top - 1] = inputCaches[id, default: .init()].sample(frame: sourceFrame, channel: track, count: source.frameCount,
                                                                                    channels: source.channelCount, read: source.interleaved)
                        }
                    }
                }
                // Fail with the exact frame and channel when the expression produces an invalid
                // sample, before any partial render can be committed.
                guard stack[0].isFinite else { throw ToolFailure.problem("The expression produced a nonfinite value at frame \(frame), channel \(channel + 1).") }
                block[offset] = stack[0]
            }
            try output.append(block)
        }
        var result = try output.finish()
        result.sourceFormat = clip.sourceFormat
        result.cuePoints = clip.cuePoints.filter { $0.frame <= count }
        return result
    }
}

private struct ExpressionSampleCache {
    var range = 0..<0
    var samples = [Double]()
    mutating func sample(frame: Int, channel: Int, count: Int, channels: Int,
                         read: (Range<Int>) throws -> [Double]) rethrows -> Double {
        // Cache a bounded source block around each miss. Sequential lookups can then reuse the same
        // interleaved samples.
        if !range.contains(frame) {
            let first = frame / 4096 * 4096
            range = first..<min(count, first + 4096)
            samples = try read(range)
        }
        return samples[(frame - range.lowerBound) * channels + channel]
    }
}

private struct ExpressionParser {
    let input: [Character]
    var cursor = 0
    var code: [AudioExpression.Operation] = []
    init(_ text: String) throws {
        guard text.utf8.count <= 4096 else { throw ToolFailure.problem("The expression exceeds 4,096 bytes.") }
        input = Array(text)
    }
    mutating func compile() throws {
        try expression(minimum: 0, depth: 0)
        skipSpaces()
        guard cursor == input.endIndex else { throw error("Unexpected character") }
    }
    private var next: Character? { cursor < input.count ? input[cursor] : nil }
    private func error(_ message: String) -> ToolFailure { .problem("\(message) at character \(cursor + 1).") }
    private mutating func skipSpaces() { while next?.isWhitespace == true { cursor += 1 } }
    private mutating func expression(minimum: Int, depth: Int) throws {
        // Limit recursive parsing so heavily nested user input cannot exhaust the parser stack.
        guard depth < 64 else { throw error("Expression nested too deeply") }
        skipSpaces()
        if next == "-" || next == "+" {
            let negate = next == "-"
            cursor += 1
            try expression(minimum: 4, depth: depth + 1)
            if negate { code.append(.negate) }
        } else { try primary(depth: depth) }
        while true {
            skipSpaces()
            guard let op = next else { return }
            let priority: Int
            switch op {
            case "<", ">": priority = 1
            case "+", "-": priority = 2
            case "*", "/", "%": priority = 3
            case "^": priority = 4
            default: return
            }
            guard priority >= minimum else { return }
            cursor += 1
            try expression(minimum: op == "^" ? priority : priority + 1, depth: depth + 1)
            code.append(.binary(op))
        }
    }
    private mutating func group(depth: Int) throws {
        guard next == "(" else { throw error("Expected (") }
        cursor += 1
        try expression(minimum: 0, depth: depth + 1)
        guard next == ")" else { throw error("Expected )") }
        cursor += 1
    }
    private mutating func primary(depth: Int) throws {
        if next == "(" { try group(depth: depth); return }
        let start = cursor
        if next?.isLetter == true {
            while next?.isLetter == true || next?.isNumber == true { cursor += 1 }
            let name = String(input[start..<cursor])
            if name == "pi" { code.append(.number(.pi)); return }
            if let variable = AudioExpression.Variable(rawValue: name) { code.append(.variable(variable)); return }
            skipSpaces()
            let action: AudioExpression.Operation
            if name == "wave" { action = .wave(0) }
            else if name.hasPrefix("wave"), let id = Int(name.dropFirst(4)), id > 0 { action = .wave(id) }
            else if let fn = AudioExpression.Function(rawValue: name) { action = .function(fn) }
            else { throw error("Unknown name ‘\(name)’") }
            try group(depth: depth)
            code.append(action)
        } else {
            while next?.isNumber == true { cursor += 1 }
            if next == "." { cursor += 1; while next?.isNumber == true { cursor += 1 } }
            if next == "e" || next == "E" {
                cursor += 1
                if next == "+" || next == "-" { cursor += 1 }
                while next?.isNumber == true { cursor += 1 }
            }
            guard cursor > start, let value = Double(String(input[start..<cursor])), value.isFinite else { throw error("Expected a number, variable or function") }
            code.append(.number(value))
        }
    }
}
