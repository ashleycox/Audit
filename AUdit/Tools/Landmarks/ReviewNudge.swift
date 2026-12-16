import SwiftUI

/// A held shortcut belongs to a single review sheet. The router sends key
/// repeats here only for frame adjustments, never for Apply or Remove.
enum ReviewNudge: String, CaseIterable {
    case startEarlier, startLater, endEarlier, endLater, rollEarlier, rollLater

    var label: String {
        switch self {
        case .startEarlier: "Start −1"
        case .startLater: "Start +1"
        case .endEarlier: "End −1"
        case .endLater: "End +1"
        case .rollEarlier: "Roll −1"
        case .rollLater: "Roll +1"
        }
    }

    var rolls: Bool { self == .rollEarlier || self == .rollLater }
    var start: Bool { self == .startEarlier || self == .startLater }
    var delta: Int { self == .startEarlier || self == .endEarlier || self == .rollEarlier ? -1 : 1 }
    var name: String { "stagedEdits." + rawValue }

    @MainActor var target: ShortcutTarget {
        .init(kind: "control", context: StagedEditsView.scope, name: name, action: "Activate", label: label)
    }
}

struct ReviewNudgeSurface: NSViewRepresentable {
    let step: (ReviewNudge) -> Bool
    let replay: () -> Void

    final class Receiver: NSView {
        var step: ((ReviewNudge) -> Bool)?
        var replay: (() -> Void)?

        static func find(in view: NSView?) -> Receiver? {
            if let receiver = view as? Receiver { return receiver }
            for child in view?.subviews ?? [] {
                if let found = find(in: child) { return found }
            }
            return nil
        }
    }

    func makeNSView(context: Context) -> Receiver { Receiver() }

    func updateNSView(_ view: Receiver, context: Context) {
        view.step = step
        view.replay = replay
    }
}
