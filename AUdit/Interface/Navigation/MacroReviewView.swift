import SwiftUI

/// A rehearsal executes an immutable copy of the draft. Keep only a small
/// report, so a long recording doesn't retain a second processed copy.
@MainActor @Observable final class MacroRehearsal: Identifiable {
    let macro: EditMacro
    let snapshot: EditMacro.Scope
    let operations: [String]
    let source: String
    private(set) var log: [String] = []
    private(set) var running = false
    @ObservationIgnored private(set) var task: Task<Void, Never>?

    init(macro: EditMacro, snapshot: EditMacro.Scope) {
        self.macro = macro
        self.snapshot = snapshot
        operations = macro.script.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        switch snapshot.source {
        case .waveform(let audio):
            let channels = snapshot.channels.map { String($0 + 1) }.joined(separator: ", ")
            source = "Waveform · \(audio.sampleRate.formatted()) Hz · Channels " + channels
        case .project(let project):
            let labels = TrackNames(tracks: project.tracks)
            let names = project.tracks.filter { snapshot.tracks.contains($0.id) }.map { labels[$0] }
            source = "Project · \(project.sampleRate.formatted()) Hz · All channels on " + names.joined(separator: ", ")
        }
    }

    func start() {
        guard !running else { return }
        running = true
        log.removeAll()
        task = Task {
            defer { running = false; task = nil }
            do {
                let result = try await macro.execute(snapshot) { [self] index in
                    guard operations.indices.contains(index) else { return }
                    log.append("\(index + 1). " + operations[index])
                }
                try Task.checkCancellation()
                if !result.staged.isEmpty {
                    log.append("Would stage \(result.staged.count) edits for review.")
                } else {
                    let count = result.audio?.duration ?? snapshot.source.duration
                    log.append("Duration · \(snapshot.source.duration.formatted()) → \(count.formatted()) frames")
                }
                if let mark = result.mark { log.append("Selection · \(mark.lowerBound.formatted())–\(mark.upperBound.formatted())") }
                log.append("Rehearsal complete. No changes made.")
            } catch is CancellationError { log.append("Stopped. No changes made.") }
            catch { log.append("Failed · " + error.localizedDescription) }
        }
    }

    func stop() { task?.cancel() }
}

struct MacroReviewView: View {
    static let scope = "Rehearse Macro"
    static let targets = Set([("start", "Rehearse"), ("stop", "Stop"), ("done", "Done")].map {
        ShortcutTarget(kind: "control", context: scope, name: "macroReview." + $0.0, action: "Activate", label: $0.1)
    })
    let preview: MacroRehearsal
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.scope).font(.title2.bold())
            Text(preview.source).lineLimit(3).helpTag(preview.source)
            Text("Run the draft on a copy of the current document. Nothing will be staged, saved or added to Undo.")
            ProcessingOrder(operations: preview.operations)
            Text("Log").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(preview.log.indices, id: \.self) { i in Text(preview.log[i]) }
                }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }.frame(minHeight: 115)
            HStack {
                if preview.running { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.disabled(preview.running).accessibilityIdentifier("macroReview.done")
                if preview.running {
                    Button("Stop") { preview.stop() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("macroReview.stop")
                } else {
                    Button("Rehearse") { preview.start() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("macroReview.start")
                }
            }
        }.padding(20).frame(minWidth: 510, minHeight: 465).shortcutScope(Self.scope)
            .interactiveDismissDisabled(preview.running).onDisappear { preview.stop() }
    }
}
