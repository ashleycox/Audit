import SwiftUI

/// A document owns its warnings. Background jobs never put an alert in
/// front of a different document, replace the first responder or make
/// the user acknowledge an error to continue editing.
@MainActor @Observable final class EditorNotices {
    private struct Entry {
        let message: String
        var playback: Bool
    }

    private var entries = [Entry]()
    var latest: String? { entries.last?.message }
    var playback: String? { entries.last(where: \.playback)?.message }
    var messages: [String] { entries.map(\.message) }

    /// Multiple paths can report one interrupted take or failed edit.
    /// Don't repeat it, but retain a separate warning if the text differs.
    /// General errors survive a successful playback retry.
    @discardableResult func add(_ text: String, playback: Bool = false) -> Bool {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return false }
        if let index = entries.firstIndex(where: { $0.message == message }) {
            if !playback, entries[index].playback { entries[index].playback = false }
            return false
        }
        entries.append(Entry(message: message, playback: playback))
        return true
    }

    func playbackResumed() {
        if entries.contains(where: \.playback) { entries.removeAll(where: \.playback) }
    }

    func dismiss() { entries.removeAll() }

    static func description(_ error: any Error) -> String? {
        let issue = OperationIssue(error)
        return issue.cancelled ? nil : issue.explanation
    }
}

extension View {
    func editorNotices(_ session: EditorSession) -> some View {
        modifier(EditorNoticeLayout(notices: session.notices, dismiss: session.notices.dismiss))
    }

    func editorNotices(_ session: TimelineSession) -> some View {
        modifier(EditorNoticeLayout(notices: session.notices) {
            session.notices.dismiss()
            session.finishTrackPresentation?()
        })
    }
}

private struct EditorNoticeLayout: ViewModifier {
    let notices: EditorNotices
    let dismiss: () -> Void

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
            if let message = notices.latest {
                EditorNoticeBar(message: message, notices: notices, dismiss: dismiss)
            }
        }
    }
}

/// The compact row costs no space until it is needed. The full text,
/// including recovery paths and earlier issues, remains selectable.
private struct EditorNoticeBar: View {
    let message: String
    let notices: EditorNotices
    let dismiss: () -> Void
    @State private var expanded = false

    var body: some View {
        Divider()
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            if expanded {
                // Use natural line wrapping for short messages and scroll
                // only when necessary. Keep the timeline usable at 320 pt.
                let text = Text(notices.messages.reversed().joined(separator: "\n\n"))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                ViewThatFits(in: .vertical) {
                    text.fixedSize(horizontal: false, vertical: true)
                    ScrollView { text }
                }.frame(maxHeight: 46)
            } else {
                Text(message).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(message)
            }
            Button {
                expanded.toggle()
            } label: {
                Text(expanded ? "Hide Details" : "Details")
            }
            .accessibilityIdentifier("editorNotice.details")
            .accessibilityLabel(expanded ? "Hide warning details" : "Show warning details")
            Button("Dismiss Warnings", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly).accessibilityIdentifier("editorNotice.dismiss")
                .help("Dismiss warnings for this document.")
        }.font(.callout).controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(.bar)
    }
}
