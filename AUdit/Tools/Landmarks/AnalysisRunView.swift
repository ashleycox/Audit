import SwiftUI

struct AnalysisRunHeader: View {
    let model: AnalysisWorkspace
    let run: AnalysisRun
    @State private var showing = false

    var body: some View {
        let state = run.state(on: model.source.revision)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(state.rawValue).fontWeight(.semibold)
                        .foregroundStyle(state == .changed ? Color.orange : .primary)
                    Text(run.method.rawValue + " · " + run.recipeName + (run.changedRecipe ? " · Criteria changed" : "")).lineLimit(1)
                }
                Text(run.scope).foregroundStyle(.secondary).lineLimit(2).helpTag(run.scope)
            }.font(.caption).accessibilityElement(children: .combine)
            Spacer()
            Button("Run Details…") { showing = true }.fixedSize().accessibilityIdentifier("analysis.details")
        }
        .sheet(isPresented: $showing) { AnalysisRunView(model: model, initial: run.id) }
    }
}

struct AnalysisRunView: View {
    let model: AnalysisWorkspace
    let initial: UUID
    @State private var selected: UUID?
    @Environment(\.dismiss) private var dismiss

    private var chosen: AnalysisRun? {
        model.results.runs.first { $0.id == (selected ?? initial) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Analysis Runs").font(.title2.bold())
            List(model.results.runs.reversed(), selection: $selected) { run in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(run.method.rawValue).fontWeight(.medium)
                        Text("· " + run.recipeName).foregroundStyle(.secondary)
                        Spacer()
                        Text(run.count == 1 ? "1 result" : "\(run.count) results").monospacedDigit()
                        Text(run.state(on: model.source.revision).rawValue)
                    }
                    Text(run.scope).font(.callout).foregroundStyle(.secondary)
                }.accessibilityElement(children: .combine).tag(run.id)
            }.accessibilityLabel("Analysis runs").accessibilityIdentifier("analysisRun.list")
                .border(.separator).frame(minHeight: 105)
            if let run = chosen {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(run.method.rawValue + " · " + run.recipeName).font(.headline)
                        Text(run.scope)
                        Text("Frames \(run.range.lowerBound) to \(run.range.upperBound) (end excluded) · \(run.rate.formatted()) Hz")
                        if let mapped = run.mapped, mapped != run.range {
                            Text("Now at frames \(mapped.lowerBound) to \(mapped.upperBound).")
                        }
                        if let query = run.query { Text("Topic · " + query) }
                        if let example = run.example { Text("Example · frames \(example.lowerBound) to \(example.upperBound)") }
                        if run.changedRecipe { Text("Criteria changed since the previous run.").fontWeight(.medium) }
                        if !run.summary.isEmpty { Text(run.summary) }
                        Divider()
                        Text("Saved criteria").font(.headline)
                        criteria(run.recipe)
                    }
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 155)
                if run.method == .recording {
                    Text("To repeat this search, choose Match a Reference Recording and select the file again.")
                } else if run.mapped == nil {
                    Text("The source changed. Mark a replacement range in the editor, then run the check again.")
                } else {
                    Text("Repeat uses the current settings. Run on Marked Range uses the editor’s selection.")
                }
                HStack {
                    Button("Select Passage") { model.selectRun(run); dismiss() }
                        .disabled(!model.canReturn(to: run)).accessibilityIdentifier("analysisRun.select")
                    Button("Repeat") { model.repeatRun(run, marked: false); dismiss() }
                        .disabled(!model.canRepeat(run, marked: false)).accessibilityIdentifier("analysisRun.repeat")
                    Button("Run on Marked Range") { model.repeatRun(run, marked: true); dismiss() }
                        .disabled(!model.canRepeat(run, marked: true)).accessibilityIdentifier("analysisRun.marked")
                    Spacer()
                    done
                }
            } else {
                Text("These results are no longer open.")
                done
            }
        }
        .padding(18).frame(minWidth: 570, idealWidth: 670, minHeight: 480, idealHeight: 580)
        .onAppear { selected = initial }
        .shortcutScope("Analysis Runs")
    }

    private var done: some View {
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("analysisRun.done")
    }

    @ViewBuilder private func criteria(_ recipe: AnalysisRecipe) -> some View {
        let quality = recipe.quality
        let pauses = quality.pauses
        let enabled = AnalysisRecipe.checks.filter(recipe.enabled.contains).map(\.checkTitle)
        Text("Checks · " + (enabled.isEmpty ? "None" : enabled.joined(separator: ", ")))
        Text("Channels · " + recipe.channels.rawValue + " · Order · " + recipe.order.rawValue)
        Text("Target \(recipe.target.formatted()) LUFS ±\(recipe.tolerance.formatted()) LU · Loudest passage \(recipe.window.formatted()) s")
        let frames = quality.overloadMinimumFrames == 1 ? "1 frame" : "\(quality.overloadMinimumFrames) frames"
        Text("Full scale \(frames) · Dropouts \(quality.dropoutMinimumMS.formatted()) ms · Level changes \(quality.transitionDecibels.formatted()) dB · Imbalance \(quality.imbalanceDecibels.formatted()) dB")
        Text("Pauses · \(pauses.threshold.formatted()) dBFS for \(pauses.minimum.formatted()) s · \(pauses.channels.rawValue)" + (pauses.channels == .one ? " \(pauses.channel)" : ""))
        Text("Merge gaps below \(pauses.gap.formatted()) s · Padding \(pauses.leading.formatted()) / \(pauses.trailing.formatted()) s · Hysteresis \(pauses.hysteresis.formatted()) dB")
        Text("Speech · \(recipe.language) · \(recipe.sensitivityName) sensitivity · Room tone \(quality.roomToneCeilingDB.formatted()) dBFS · Sound confidence \(recipe.minimumConfidence.formatted(.percent))")
        Text("Sound similarity \(recipe.soundSimilarity.formatted(.percent)) · \(recipe.processor) · Topic similarity \(recipe.topicSimilarity.formatted(.percent)) · \(recipe.limit) ranked results · \(recipe.words) repeated words")
    }

    static let targets: Set<ShortcutTarget> = Set([
        ("list", "Analysis runs"), ("select", "Select Passage"), ("repeat", "Repeat"),
        ("marked", "Run on Marked Range"), ("done", "Done")
    ].map { ShortcutTarget(kind: "control", context: "Analysis Runs", name: "analysisRun." + $0.0,
                           action: $0.0 == "list" ? "Focus" : "Activate", label: $0.1) })
}
