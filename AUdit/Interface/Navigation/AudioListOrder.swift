import SwiftUI

/// Every browser uses the same sort menu and a stable row identifier.
/// Position and slot number remain deterministic tie breakers.
enum AudioListOrder: String {
    case position = "Position", slot = "Slot", name = "Name", duration = "Duration", reverse = "Reverse order"

    func precedes(_ left: String, _ right: String) -> Bool? {
        let compare = left.localizedStandardCompare(right)
        return compare == .orderedSame ? nil : compare == .orderedAscending
    }

    static func picker(_ selection: Binding<Self>, choices: [Self], identifier: String) -> some View {
        Picker("Sort by", selection: selection) {
            ForEach(choices, id: \.self) { Text($0.rawValue) }
        }.fixedSize().controlSize(.small).accessibilityIdentifier(identifier)
    }
}

extension EditorSession {
    /// Reveal centres the viewport. Neither the playback position nor
    /// the brackets follow the marker until the editor asks them to.
    func revealMarker(at frame: Int) {
        guard canUseMarker(at: frame) else { return }
        let count = min(visibleRange.count, max(1, Int(clip.sampleRate * 5)))
        let lower = min(clip.frameCount - count, max(0, frame - count / 2))
        setViewportByUser(lower..<(lower + count))
    }

    func previewMarker(at frame: Int, using player: RowAudition) {
        guard canUseMarker(at: frame) else { return }
        let options = AuditionContext(.marker, defaults)
        let span = options.span(around: frame..<frame, in: 0..<clip.frameCount, rate: clip.sampleRate)
        guard !span.range.isEmpty else { return }
        halt()
        player.play(clip, range: span.range, channels: playbackChannelScope, sequence: try? options.sequence(for: span.range, rate: clip.sampleRate))
        if let message = span.message { speech.speak(message) }
    }
}

extension ClipboardLibrary.Item {
    var formatSummary: String {
        EditorTime.string(frame: frames, rate: rate) + " · " + channels.formatted() + " ch · " + rate.formatted() + " Hz"
    }

    var slotSummary: String { "Slot " + String(id) + " · " + name + " · " + formatSummary }
}

extension ClipboardSlots {
    func rows(matching query: String, order: AudioListOrder) -> [Int] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return ClipboardLibrary.slots.filter { number in
            let detail = items[number]?.slotSummary ?? "Slot \(number) " + (unreadable.contains(number) ? "Unreadable" : "Empty")
            return terms.allSatisfy { detail.localizedStandardContains(String($0)) }
        }.sorted { left, right in
            if order == .reverse { return left > right }
            guard let a = items[left], let b = items[right] else {
                return order == .slot || (items[left] == nil) == (items[right] == nil) ? left < right : items[left] != nil
            }
            if order == .name, let first = order.precedes(a.name, b.name) { return first }
            let first = Double(a.frames) / a.rate, second = Double(b.frames) / b.rate
            if order == .duration, first != second { return first < second }
            return left < right
        }
    }
}
