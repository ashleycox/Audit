import SwiftUI

/// Listening preferences belong to an open comparison. Setting a local
/// override never rewrites a preset or alters the processor's parameters.
struct ComparisonOptions: Equatable, Sendable {
    enum Basis: String, CaseIterable, Sendable { case integrated = "Integrated loudness", rms = "RMS", peak = "Sample peak" }
    enum Tail: String, CaseIterable, Sendable {
        case limit = "Use preview duration", include = "Hear the full tail", trim = "Stop at selection end"
    }
    var match: Bool
    var basis: Basis
    var follow: Bool
    var context: Bool
    var tail: Tail

    init(defaults: UserDefaults = .standard) {
        match = defaults.bool(forKey: "compare.match")
        basis = Basis(rawValue: defaults.string(forKey: "compare.basis") ?? "") ?? .integrated
        follow = defaults.object(forKey: "compare.follow") as? Bool ?? true
        context = defaults.bool(forKey: "compare.context")
        tail = Tail(rawValue: defaults.string(forKey: "compare.tail") ?? "") ?? .limit
    }

    @MainActor static let entries: [SettingEntry] = [
        .init(pane: .effects, key: "compare.match", label: "Match preview loudness", factory: false, keywords: "A/B comparison level gain"),
        .init(pane: .effects, key: "compare.basis", label: "Match by", factory: Basis.integrated.rawValue, keywords: "measurement peak RMS LUFS"),
        .init(pane: .effects, key: "compare.follow", label: "Keep position when switching", factory: true, keywords: "A/B restart"),
        .init(pane: .effects, key: "compare.context", label: "Include other channels or the project mix", factory: false, keywords: "preview context"),
        .init(pane: .effects, key: "compare.tail", label: "Effect tails", factory: Tail.limit.rawValue, keywords: "preview echo reverb")
    ]
}

struct ComparisonSettings: View {
    @AppStorage("compare.match") private var match = false
    @AppStorage("compare.basis") private var basis = ComparisonOptions.Basis.integrated
    @AppStorage("compare.follow") private var follow = true
    @AppStorage("compare.context") private var context = false
    @AppStorage("compare.tail") private var tail = ComparisonOptions.Tail.limit
    var body: some View {
        SettingsSection(.comparison) {
            Toggle("Match preview loudness", isOn: $match).accessibilityIdentifier("compare.match")
            ComparisonFields(basis: $basis, follow: $follow, tail: $tail)
            Toggle("Include other channels or the project mix", isOn: $context).accessibilityIdentifier("compare.context")
            Text("These choices affect previews only. Short or very quiet clips use RMS when integrated loudness is unavailable.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ComparisonFields: View {
    @Binding var basis: ComparisonOptions.Basis
    @Binding var follow: Bool
    @Binding var tail: ComparisonOptions.Tail
    var fixedLength = false
    var body: some View {
        Picker("Match by", selection: $basis) {
            ForEach(ComparisonOptions.Basis.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.accessibilityIdentifier("compare.basis")
        Toggle("Keep position when switching", isOn: $follow).accessibilityIdentifier("compare.follow")
        if !fixedLength {
            Picker("Effect tails", selection: $tail) {
                ForEach(ComparisonOptions.Tail.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.accessibilityIdentifier("compare.tail")
        }
    }
}

struct ComparisonMenu: View {
    @Binding var options: ComparisonOptions
    var fixedLength = false
    var context: String?
    var body: some View {
        Menu {
            ComparisonFields(basis: $options.basis, follow: $options.follow, tail: $options.tail, fixedLength: fixedLength)
            if let context { Toggle(context, isOn: $options.context) }
        } label: {
            Label("Listening Options", systemImage: "headphones")
        }.labelStyle(.iconOnly).fixedSize().accessibilityLabel("Listening Options")
            .accessibilityIdentifier("Listening Options")
            .helpTag("Change these listening options for this window only.")
    }
}

/// The playback version and its measured compensation are updated together
/// only after playback starts. A pending render can have a different target.
struct ComparisonStatus: Equatable {
    var playing: String?
    var preparing: String?
    var text: String? {
        guard let preparing else { return playing }
        return [playing, "Preparing " + preparing + "…"].compactMap { $0 }.joined(separator: " · ")
    }

    mutating func started(_ label: String, range: Range<Int>, gain: String, count: Int) {
        preparing = nil
        let extent = "frames \(range.lowerBound)–\(range.upperBound - 1)"
        let length = count == range.count ? "" : " · \(count) output frames"
        playing = "\(label) · \(extent)\(length) · \(gain)"
    }
}
