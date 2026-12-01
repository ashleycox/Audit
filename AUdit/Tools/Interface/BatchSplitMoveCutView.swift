import SwiftUI

struct BatchSplitMoveCutView: View {
    private enum Unit { case frames, seconds }

    let cut: BatchSplitSetup.CutAdjustment
    let cancel: () -> Void
    let move: (Int) throws -> Void
    @Environment(\.locale) private var locale
    @FocusState private var fieldFocused: Bool
    @State private var unit = Unit.frames
    @State private var position: String
    @State private var error: String?

    init(cut: BatchSplitSetup.CutAdjustment, cancel: @escaping () -> Void, move: @escaping (Int) throws -> Void) {
        self.cut = cut
        self.cancel = cancel
        self.move = move
        _position = State(initialValue: cut.frame.formatted(.number.grouping(.never)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Move Cut \(cut.number.formatted())").font(.headline).accessibilityAddTraits(.isHeader)
            Text(cut.file.lastPathComponent).lineLimit(2).truncationMode(.middle)
            Picker("Units", selection: $unit) {
                Text("Sample frames").accessibilityIdentifier("batchSplit.cutFrames").tag(Unit.frames)
                Text("Seconds").accessibilityIdentifier("batchSplit.cutSeconds").tag(Unit.seconds)
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            .onChange(of: unit) { previous, next in
                position = frame(in: previous).map { formatted($0, in: next) } ?? ""
            }
            HStack(spacing: 8) {
                Text("Cut position").accessibilityHidden(true)
                TextField("Cut position", text: $position)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .accessibilityIdentifier("batchSplit.cutPosition")
                    .background {
                        BatchSplitControlAccess(id: "batchSplit.cutPosition", label: "Cut position", control: .textField)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
            }
            Text("Enter a position from \(formatted(cut.allowedFrames.lowerBound, in: unit)) to \(formatted(cut.allowedFrames.upperBound, in: unit)) \(unit == .frames ? "sample frames" : "seconds").")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", role: .cancel, action: cancel)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("batchSplit.cancelMove")
                Button("Move Cut") {
                    guard let newFrame else { return }
                    do { try move(newFrame) }
                    catch { self.error = error.localizedDescription }
                }
                .disabled(newFrame == nil)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("batchSplit.applyMove")
            }
        }
        .padding(20)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .shortcutScope(BatchSplitShortcuts.moveCutScope)
        .onAppear { fieldFocused = true }
        .onChange(of: position) { error = nil }
    }

    private var newFrame: Int? {
        // Both units ultimately identify a sample frame. Only enable a move that changes the cut
        // and leaves valid neighboring pieces.
        guard let frame = frame(in: unit), frame != cut.frame, cut.allowedFrames.contains(frame) else { return nil }
        return frame
    }

    private func frame(in unit: Unit) -> Int? {
        switch unit {
        case .frames: BatchSplitSetup.wholeNumber(position, locale: locale)
        case .seconds: BatchSplitSetup.positiveSeconds(position, locale: locale)
            .flatMap { Int(exactly: ($0 * cut.sampleRate).rounded()) }
        }
    }

    private func formatted(_ frame: Int, in unit: Unit) -> String {
        switch unit {
        case .frames: frame.formatted(.number.locale(locale).grouping(.never))
        case .seconds: (Double(frame) / cut.sampleRate)
            .formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(0...secondsPrecision)))
        }
    }

    private var secondsPrecision: Int {
        // Keep enough digits for the displayed time to round back to its frame.
        max(3, Int(log10(cut.sampleRate).rounded(.up)))
    }
}
