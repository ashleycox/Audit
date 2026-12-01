import AppIntents

enum FindingIntentAction: String, AppEnum {
    case next, previous, audition, select, cue, stop
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Finding action" }
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] {
        [.next: "Next finding", .previous: "Previous finding", .audition: "Audition finding",
         .select: "Select finding range", .cue: "Add marker at finding", .stop: "Stop audition"]
    }
    var command: EditorCommand {
        switch self {
        case .next: .nextFinding
        case .previous: .previousFinding
        case .audition: .auditionFinding
        case .select: .selectFinding
        case .cue: .addFindingCue
        case .stop: .stopFindingAudition
        }
    }
}

struct NavigateAudioFindingIntent: AppIntent {
    static var title: LocalizedStringResource { "Use Audio Finding" }
    static var description: IntentDescription { "Navigate, audition, select or mark an analysed passage in the active AUdit document." }
    static var supportedModes: IntentModes { .foreground }
    @Parameter(title: "Action") var action: FindingIntentAction
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let doc = AnalysisWindows.target(ApplicationActions.current),
              AnalysisWindows.perform(action.command, document: doc) else {
            throw ToolFailure.problem("Open an analysed document and choose an available finding.")
        }
        let model = AnalysisWindows.model(doc)
        // Wait for audition setup before reporting success because preparing playback can fail
        // after the command is accepted.
        if action == .audition {
            await model.waitForOperation()
            if let message = model.operationError { throw ToolFailure.problem(message) }
        }
        return .result(dialog: IntentDialog(stringLiteral: model.status))
    }
}

struct AuditionNextFindingIntent: AppIntent {
    static var title: LocalizedStringResource { "Audition Next Finding" }
    static var supportedModes: IntentModes { .foreground }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let doc = AnalysisWindows.target(ApplicationActions.current),
              AnalysisWindows.perform(.auditionNextFinding, document: doc) else {
            throw ToolFailure.problem("There is no next finding in the active document.")
        }
        let model = AnalysisWindows.model(doc)
        await model.waitForOperation()
        if let message = model.operationError { throw ToolFailure.problem(message) }
        return .result(dialog: IntentDialog(stringLiteral: model.status))
    }
}

struct AddCueHereIntent: AppIntent {
    static var title: LocalizedStringResource { "Add Marker Here" }
    static var supportedModes: IntentModes { .foreground }
    @Parameter(title: "Name", default: "Marker") var name: String
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let doc = AnalysisWindows.target(ApplicationActions.current),
              AnalysisWindows.can(.addCueAtPosition, document: doc) else {
            throw ToolFailure.problem("Open an editable audio document.")
        }
        let model = AnalysisWindows.model(doc)
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        model.addCueHere(label.isEmpty ? "Marker" : label)
        return .result(dialog: IntentDialog(stringLiteral: model.status))
    }
}

struct AudioFindingShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AuditionNextFindingIntent(), phrases: ["Audition next finding in \(.applicationName)"],
                    shortTitle: "Audition Next Finding", systemImageName: "play.circle")
        AppShortcut(intent: AddCueHereIntent(), phrases: ["Add a marker here in \(.applicationName)"],
                    shortTitle: "Add Marker Here", systemImageName: "bookmark")
    }
}
