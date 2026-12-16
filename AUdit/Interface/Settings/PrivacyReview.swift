import SwiftUI

/// Read the effective domain at the point work begins. The two opt-outs
/// are independent of document recovery and explicit Save Analysis.
enum WorkPrivacy {
    static let analysis = "privacy.keepAnalysis"
    static let commands = "privacy.rememberCommands"

    static func enabled(_ key: String, in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}

/// Keep the inventory in the project's settings window. Never inspect
/// whichever other document happens to become key while this sheet is up.
struct PrivacyReview: View {
    static let scope = "Privacy Review"
    let navigation: SettingsNavigation
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ProjectListeningPreview.preferenceKey) private var preview = false
    @AppStorage("keepRecordingHistory") private var recordingHistory = true
    @AppStorage(WorkPrivacy.analysis) private var analysis = true
    @AppStorage(WorkPrivacy.commands) private var commands = true

    init(navigation: SettingsNavigation) {
        self.navigation = navigation
        // A sheet has a separate hosting root. Bind the controls themselves
        // to the owner, even when no default store arrives from a parent.
        let defaults = navigation.defaults
        _preview = AppStorage(wrappedValue: false, ProjectListeningPreview.preferenceKey, store: defaults)
        _recordingHistory = AppStorage(wrappedValue: true, "keepRecordingHistory", store: defaults)
        _analysis = AppStorage(wrappedValue: true, WorkPrivacy.analysis, store: defaults)
        _commands = AppStorage(wrappedValue: true, WorkPrivacy.commands, store: defaults)
    }

    static func inventory(_ project: TimelineProject) -> String {
        let text: String
        if let saved = project.attachedAnalysis {
            let captions = saved.archive.captions.count
            text = "Attached analysis includes \(captions) caption\(captions == 1 ? "" : "s")."
        } else { text = "No attached analysis." }
        let files = project.referencedMedia.count, versions = project.reviewVersions.count
        let sources = files == 1 ? "1 source file" : "\(files) source files"
        let history = versions == 1 ? "1 saved version" : "\(versions) saved versions"
        let pending = project.review == nil ? "" : " The current edit list travels with the project."
        return "\(sources), \(history). \(text)\(pending)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Privacy Review").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            if let owner = navigation.owner {
                                Text(Self.inventory(owner.project)).fontWeight(.medium)
                                Toggle("Keep the last 50 project edits", isOn: Binding(
                                    get: { owner.project.keepsEditHistory }, set: owner.setEditHistory))
                                    .disabled(!owner.editingAvailable || owner.captureStarting)
                                    .accessibilityIdentifier("privacy.history")
                                if !owner.project.reviewVersions.isEmpty {
                                    Text("Turning history off leaves saved versions in place.").font(.callout)
                                }
                            }
                            Text("The package includes project settings and complete source files, including audio outside clip edges. A saved version may keep a deleted passage.")
                            Toggle("Include listening preview in saved projects", isOn: $preview)
                                .accessibilityIdentifier(ProjectListeningPreview.preferenceKey)
                            Text(preview ? "Finder can play up to eight seconds of the mix." : "The next project save leaves out the Finder audio preview.")
                                .font(.callout)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    } label: { Text("In the project").font(.headline) }
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("Remember Run Command searches and commands", isOn: $commands)
                                .accessibilityIdentifier(WorkPrivacy.commands)
                            Toggle("Keep analysis between scopes and with new takes", isOn: $analysis)
                                .accessibilityIdentifier(WorkPrivacy.analysis)
                            Toggle("Save recording history with new takes", isOn: $recordingHistory)
                                .accessibilityIdentifier("keepRecordingHistory")
                            Text(recordingHistory ? (analysis ? "New take folders can include captions, detected sounds, levels, warnings and markers." :
                                "New take histories keep levels, warnings and markers. Captions and detected sounds stay out.") :
                                "New take folders keep the audio and recovery information only.")
                            Text("These choices leave recovery, existing files and saved searches in place. You can still save or attach an analysis explicitly.")
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
                    } label: { Text("On this Mac").font(.headline) }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Export and sharing").font(.headline)
                        Text("An audio export can carry tags, artwork, markers and a broadcast clock. Check the selected formats in Export. For a project ZIP, review the contents in Share Project Archive. A redacted copy contains one mixed track. Listen for private speech before sharing.")
                    }
                }.padding(4).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Changes take effect as you make them.").foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).accessibilityIdentifier("privacy.done")
            }
        }.padding(18).frame(minWidth: 530, idealWidth: 620, minHeight: 420, idealHeight: 620)
            .shortcutScope(Self.scope)
    }
}
