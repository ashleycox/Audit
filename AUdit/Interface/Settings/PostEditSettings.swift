import SwiftUI

struct PostEditSettings: View {
    var body: some View {
        Section("After editing") {
            ForEach(PostEditFamily.allCases, id: \.self) { PostEditRow($0) }
            Text("Keep previous range preserves the head and brackets at their original frame numbers, up to the new end. Playback can continue during an edit.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct PostEditRow: View {
    let family: PostEditFamily
    @AppStorage private var rule: PostEditFamily.Rule

    init(_ family: PostEditFamily) {
        self.family = family
        _rule = AppStorage(wrappedValue: .standard, family.key)
    }

    var body: some View {
        Picker(family.title, selection: $rule) {
            ForEach(PostEditFamily.Rule.allCases, id: \.self) { Text($0.rawValue) }
        }.accessibilityIdentifier(family.key)
    }
}
