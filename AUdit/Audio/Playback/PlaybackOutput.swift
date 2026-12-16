import AVFAudio
import Observation
import Synchronization

enum PlaybackChannelMode: Int, CaseIterable, Sendable {
    case stereo = 0
    case mono = 1
    case leftToBoth = 2
    case rightToBoth = 3

    static let key = "auditionChannelMode"

    var title: String {
        switch self {
        case .stereo: "Stereo"
        case .mono: "Mono"
        case .leftToBoth: "Left to Both"
        case .rightToBoth: "Right to Both"
        }
    }

    func apply(to buffer: AVAudioPCMBuffer) {
        guard self != .stereo, buffer.format.channelCount == 2, !buffer.format.isInterleaved,
              let planes = buffer.floatChannelData else { return }
        // Apply listening modes only to the disposable planar playback buffer. The document's
        // stored channels and subsequent exports retain their original samples.
        let left = planes[0], right = planes[1], count = Int(buffer.frameLength)
        switch self {
        case .stereo: break
        case .mono:
            for frame in 0..<count {
                let mixed = left[frame] * 0.5 + right[frame] * 0.5
                left[frame] = mixed
                right[frame] = mixed
            }
        case .leftToBoth: right.update(from: left, count: count)
        case .rightToBoth: left.update(from: right, count: count)
        }
    }
}

/// The playback producer reads the current mode between queued blocks.
final class PlaybackChannelRouting: Sendable {
    private let current: Atomic<Int>

    init(_ mode: PlaybackChannelMode) { current = Atomic(mode.rawValue) }

    var mode: PlaybackChannelMode {
        get { PlaybackChannelMode(rawValue: current.load(ordering: .relaxed)) ?? .stereo }
        set { current.store(newValue.rawValue, ordering: .relaxed) }
    }
}

/// Project transports follow both their own changes and inherited app
/// settings while playing. The audio producer only sees the atomic route.
@MainActor final class ListeningModePreferences {
    private let defaults: UserDefaults
    let routing: PlaybackChannelRouting
    private var observer: NSObjectProtocol?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        routing = PlaybackChannelRouting(.stereo)
        refresh()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        routing.mode = PlaybackChannelMode(rawValue: defaults.integer(forKey: PlaybackChannelMode.key)) ?? .stereo
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}

@MainActor @Observable final class PlaybackOutput {
    static let shared = PlaybackOutput()
    private let defaults: UserDefaults
    @ObservationIgnored private let players = NSHashTable<AVAudioPlayerNode>.weakObjects()
    private(set) var volume: Double
    private(set) var balance: Double
    private(set) var channelMode: PlaybackChannelMode
    @ObservationIgnored let channelRouting: PlaybackChannelRouting

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        volume = Self.value(defaults.object(forKey: "auditionVolume") as? Double, within: 0...1, fallback: 1)
        balance = Self.value(defaults.object(forKey: "auditionBalance") as? Double, within: -1...1, fallback: 0)
        let mode = PlaybackChannelMode(rawValue: defaults.integer(forKey: PlaybackChannelMode.key)) ?? .stereo
        channelMode = mode
        channelRouting = PlaybackChannelRouting(mode)
    }

    /// Active output can differ from the next requested output. Track the
    /// actual engine device without extending the lifetime of its transport.
    private struct Connection {
        weak var player: AVAudioPlayerNode?
        weak var defaults: UserDefaults?
        let route: OutputRouting.Route
    }
    private var connections: [Connection] = []

    func activeRoutes(for defaults: UserDefaults) -> [OutputRouting.Route] {
        connections.compactMap { $0.defaults === defaults && $0.player != nil ? $0.route : nil }
    }

    func attach(_ player: AVAudioPlayerNode, defaults: UserDefaults, route: OutputRouting.Route?) {
        players.add(player)
        apply(to: player)
        connections.removeAll { $0.player == nil || $0.player === player }
        if let route { connections.append(Connection(player: player, defaults: defaults, route: route)) }
    }

    func detach(_ player: AVAudioPlayerNode) {
        players.remove(player)
        connections.removeAll { $0.player == nil || $0.player === player }
    }

    func setChannelMode(_ mode: PlaybackChannelMode) {
        defaults.set(mode.rawValue, forKey: PlaybackChannelMode.key)
        refreshChannelMode()
    }

    func refreshChannelMode() {
        let mode = PlaybackChannelMode(rawValue: defaults.integer(forKey: PlaybackChannelMode.key)) ?? .stereo
        if channelMode != mode { channelMode = mode }
        channelRouting.mode = mode
    }

    func set(volume: Double, balance: Double) {
        self.volume = Self.value(volume, within: 0...1, fallback: self.volume)
        self.balance = Self.value(balance, within: -1...1, fallback: self.balance)
        for player in players.allObjects { apply(to: player) }
        defaults.set(self.volume, forKey: "auditionVolume")
        defaults.set(self.balance, forKey: "auditionBalance")
    }

    private func apply(to player: AVAudioPlayerNode) {
        player.volume = Float(volume)
        player.pan = Float(balance)
    }

    private static func value(_ input: Double?, within range: ClosedRange<Double>, fallback: Double) -> Double {
        guard let input, input.isFinite else { return fallback }
        return min(range.upperBound, max(range.lowerBound, input))
    }
}
