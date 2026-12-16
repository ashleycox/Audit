import Foundation

/// Transport commands have independent destinations. A stopped audition
/// whose playback clock does not drive the head keeps its existing anchor.
struct PlaybackRules {
    enum Stop: String, CaseIterable {
        case here = "Stop in place"
        case start = "Return to playback start"
    }
    enum End: String, CaseIterable {
        case finish = "Stay at the finish"
        case start = "Return to selection start"
        case origin = "Return to previous position"
    }

    let stop: Stop
    let end: End
    let pause: Double

    init(_ defaults: UserDefaults) {
        stop = Stop(rawValue: defaults.string(forKey: "transport.stopRule") ?? "") ?? .here
        end = End(rawValue: defaults.string(forKey: "transport.selectionEnd") ?? "") ?? .finish
        let delay = defaults.double(forKey: "transport.passPause")
        pause = delay.isFinite ? max(0, min(delay, 60)) : 0
    }

    func selectionDestination(start: Int, finish: Int, origin: Int) -> Int {
        switch end {
        case .finish: finish
        case .start: start
        case .origin: origin
        }
    }

    func pauseFrames(rate: Double) -> Int { Int(exactly: (pause * rate).rounded()) ?? 0 }
}
