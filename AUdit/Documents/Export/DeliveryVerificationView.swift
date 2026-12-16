import SwiftUI

struct DeliveryVerificationView: View {
    let options: MultipleExportOptions
    let correct: (AudioEncoding, ExportCorrection) -> Void
    let returnToSource: (DeliveryVerification.Report) -> Void
    @State private var selection: URL?
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Verification Results").font(.headline)
            Text(options.verificationMessage).font(.callout).textSelection(.enabled)
            if !options.verificationResults.isEmpty {
                // Resolve the selected ID against the current results because starting another
                // export can replace the rows while this view is open.
                let selected = options.verificationResults.first(where: { $0.id == selection })
                HStack(alignment: .top, spacing: 12) {
                    List(options.verificationResults, selection: $selection) { report in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(report.displayPath).fontWeight(.medium).lineLimit(2).truncationMode(.middle)
                            Text(report.status).font(.callout).foregroundStyle(.secondary)
                        }
                        .tag(report.id)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(report.url.path(percentEncoded: false))
                        .accessibilityValue(report.status)
                    }
                    .listStyle(.bordered).frame(minWidth: 132, idealWidth: 176, maxWidth: 208)
                    .focused($listFocused)
                    .accessibilityLabel("Verified output files").accessibilityIdentifier("export.delivery.files")
                    if let selected { details(selected).id(selected.id) }
                }
                if let selected, selected.flaggedFrame != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) { passageButtons(selected) }
                        VStack(alignment: .leading, spacing: 4) { passageButtons(selected) }
                    }
                }
            } else { Spacer() }
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: options.verificationResults.first?.id, initial: true) {
            if selection == nil {
                selection = options.verificationResults.first?.id
                listFocused = selection != nil
            }
        }
        .onChange(of: selection) { options.previewPlayback.resetDelivery() }
        .onDisappear { options.previewPlayback.resetDelivery() }
    }

    private func details(_ report: DeliveryVerification.Report) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(report.displayPath).fontWeight(.medium).textSelection(.enabled)
                ForEach(report.findings.indices, id: \.self) { index in
                    Text(report.findings[index].message).textSelection(.enabled)
                }
                let corrections = Set(report.findings.map(\.correction))
                ForEach(ExportCorrection.allCases.filter(corrections.contains), id: \.self) { target in
                    Button("Edit " + target.rawValue) { correct(report.expectation.encoding, target) }
                        .accessibilityIdentifier("export.fix." + target.field).disabled(options.job.running)
                }
                if let reading = report.reading {
                    Text(measurements(reading)).monospacedDigit().textSelection(.enabled)
                }
                if let frame = report.flaggedFrame, let reading = report.reading {
                    let seconds = (Double(frame) / reading.rate).formatted(.number.precision(.fractionLength(3)))
                    Text("Flagged passage at \(seconds) seconds, frame \(frame.formatted()).")
                        .font(.callout).foregroundStyle(.secondary)
                    if report.sourceFrame == nil {
                        Text("This passage has no matching source position.").font(.callout).foregroundStyle(.secondary)
                    } else if options.sourceNavigation?.canGo(to: report) != true {
                        Text("The source position is no longer available in the editor.").font(.callout).foregroundStyle(.secondary)
                    }
                }
                if let error = options.previewPlayback.deliveryError { Text(error).foregroundStyle(.red) }
                if options.previewPlayback.mode == .delivery {
                    Text(options.previewPlayback.preparing ? "Preparing flagged passage…" : "Playing flagged passage")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func passageButtons(_ report: DeliveryVerification.Report) -> some View {
        Button("Play Flagged Passage") { options.previewPlayback.playFlaggedPassage(report) }
            .accessibilityIdentifier("export.delivery.play")
            .disabled(options.previewPlayback.mode == .delivery)
        Button("Stop Flagged Passage") { options.previewPlayback.stop() }
            .accessibilityIdentifier("export.delivery.stop")
            .disabled(options.previewPlayback.mode != .delivery)
        Button("Go to Source Passage") { returnToSource(report) }
            .accessibilityIdentifier("export.delivery.source")
            .disabled(options.job.running || options.sourceNavigation?.canGo(to: report) != true)
    }

    private func measurements(_ reading: DeliveryVerification.Reading) -> String {
        let duration = (Double(reading.frames) / reading.rate).formatted(.number.precision(.fractionLength(3)))
        let channels = reading.channels == 1 ? "1 channel" : "\(reading.channels.formatted()) channels"
        let loudness = reading.loudness.map { DeliveryVerification.level($0) + " LUFS" } ?? "unavailable"
        let peak: String
        if let value = reading.truePeak {
            if let db = value.decibels, let channel = reading.peakChannel { peak = DeliveryVerification.level(db) + " dBTP on channel " + channel.formatted() }
            else { peak = "silent" }
        } else { peak = "unavailable" }
        let markers = reading.markerCount.map { $0 == 1 ? "1 marker" : "\($0.formatted()) markers" } ?? "Marker check unavailable for this format"
        return [
            "\(reading.rate.formatted()) Hz · \(channels)",
            "\(duration) seconds · \(reading.frames.formatted()) frames",
            "Integrated loudness \(loudness)",
            "True peak \(peak)",
            markers
        ].joined(separator: "\n")
    }
}
