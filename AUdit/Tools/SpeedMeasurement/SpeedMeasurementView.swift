import AppKit
import SwiftUI

struct SpeedMeasurementView: View {
    @Bindable var model: SpeedMeasurementModel
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 0) {
            meter
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    inputs
                    measurementSettings
                    if let report = model.report {
                        SpeedMeasurementSummary(report: report)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
            }
            Divider()
            controls
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .frame(minWidth: 560, minHeight: 540)
        .background(Color(nsColor: .windowBackgroundColor))
        .shortcutScope(SpeedMeasurementShortcuts.scope)
        .onAppear { model.refreshInputs() }
        .onChange(of: model.tracks.map(\.id)) { model.projectDidChange() }
        .onChange(of: model.selectedTrack?.input) { model.trackRouteDidChange() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if let window = notification.object as? NSWindow, window.windowController?.document is NSDocument {
                Task { @MainActor in model.projectDidChange() }
            }
        }
    }

    private var meter: some View {
        let reading = model.displayReading
        let title = frequencyTitle(hasReading: reading != nil)
        let frequency = reading?.frequency.formatted(.number.precision(.fractionLength(2)).locale(locale))
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(frequency.map { "\($0) Hz" } ?? "—")
                .font(.system(size: 38, weight: .light))
                .monospacedDigit()
                .accessibilityLabel("\(title), \(frequency.map { "\($0) hertz" } ?? "no reading")")
                .accessibilityIdentifier("speedMeasurement.frequency")
            if let reading {
                HStack(spacing: 12) {
                    LabeledContent("Speed error", value: percent(reading.errorPercent, signed: true))
                    if let rpm = reading.rpm {
                        LabeledContent("Speed", value: "\(rpm.formatted(.number.precision(.fractionLength(3)))) RPM")
                    }
                }
                .font(.callout)
                .monospacedDigit()
            } else {
                Text(model.liveProblem ?? "Play a steady test tone on the selected input.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 740, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private func frequencyTitle(hasReading: Bool) -> String {
        guard hasReading else { return "Frequency" }
        // Distinguish a retained sample result from an actively updating input measurement in the
        // visible and spoken label.
        guard model.liveReading != nil else { return "Last sample mean frequency" }
        return model.phase == .monitoring || model.phase == .capturing ? "Live frequency" : "Last live frequency"
    }

    private var inputs: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Picker("Source", selection: $model.source) {
                            Text(SpeedMeasurementModel.Source.device.rawValue).tag(SpeedMeasurementModel.Source.device)
                            if !model.tracks.isEmpty || model.source == .track {
                                Text(SpeedMeasurementModel.Source.track.rawValue).tag(SpeedMeasurementModel.Source.track)
                            }
                        }
                        .accessibilityIdentifier("speedMeasurement.source")
                        .disabled(model.tracks.isEmpty)
                        Button("Refresh Inputs", action: model.refreshInputs)
                            .accessibilityIdentifier("speedMeasurement.refresh")
                            .gridColumnAlignment(.trailing)
                            .disabled(model.loadingInputs)
                    }
                    GridRow {
                        if model.source == .device {
                            Picker("Device", selection: $model.device) {
                                if model.selectedDevice == nil {
                                    Text(model.device == nil ? "Choose a device" : "Unavailable device").tag(model.device)
                                }
                                ForEach(model.devices) { choice in Text(choice.name).tag(Optional(choice.id)) }
                            }
                            .accessibilityIdentifier("speedMeasurement.device")
                            .disabled(model.devices.isEmpty)
                            if let device = model.selectedDevice {
                                channelPicker(count: device.channels, selection: $model.channel)
                            }
                        } else {
                            let tracks = model.tracks
                            let names = TrackNames(tracks: tracks)
                            Picker("Track", selection: $model.track) {
                                if model.selectedTrack == nil { Text("Choose a track").tag(Optional<UUID>.none) }
                                ForEach(tracks) { track in Text(names[track]).tag(Optional(track.id)) }
                            }
                            .accessibilityIdentifier("speedMeasurement.track")
                            .disabled(model.tracks.isEmpty)
                            if let count = model.trackChannelCount {
                                channelPicker(count: count, selection: $model.trackChannel)
                            }
                        }
                    }
                }
                if let note = model.inputNote {
                    Text(note).font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            heading("Audio Input")
        }
        .pickerStyle(.menu)
        .disabled(model.isBusy)
    }

    private func channelPicker(count: Int, selection: Binding<Int>) -> some View {
        Picker("Input channel", selection: selection) {
            ForEach(0..<count, id: \.self) { channel in
                Text("Channel \(channel + 1)").tag(channel)
            }
        }
        .accessibilityIdentifier("speedMeasurement.channel")
        .disabled(count < 2)
    }

    private var measurementSettings: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Picker("Reference tone", selection: $model.reference) {
                            ForEach(SpeedReference.allCases) { reference in Text(reference.rawValue).tag(reference) }
                        }
                        .accessibilityIdentifier("speedMeasurement.reference")
                        numberField("Nominal speed (RPM)", id: "rpm", text: $model.nominalRPM, prompt: "Optional")
                    }
                    if model.reference == .custom {
                        GridRow {
                            numberField("Custom frequency (Hz)", id: "customReference", text: $model.customReference, prompt: "Hertz")
                        }
                    }
                    GridRow {
                        Picker("Measurement method", selection: $model.detector) {
                            ForEach(SpeedDetector.allCases) { detector in Text(detector.rawValue).tag(detector) }
                        }
                        .accessibilityIdentifier("speedMeasurement.detector")
                        .gridCellColumns(2)
                    }
                    GridRow {
                        Picker("Weighting", selection: $model.weighting) {
                            ForEach(SpeedMeasurement.Weighting.allCases, id: \.self) { weighting in
                                Text(weighting.title).tag(weighting)
                            }
                        }
                        .accessibilityIdentifier("speedMeasurement.weighting")
                        numberField("Capture duration (seconds)", id: "duration", text: $model.duration)
                    }
                }
                if let issue = model.settingsIssue(timed: true, locale: locale) {
                    Text(issue).font(.callout).foregroundStyle(.secondary)
                } else if model.detector.reference != nil, let reference = model.referenceFrequency(locale: locale) {
                    Text(model.detector.usesSuggestedSettings(referenceFrequency: reference, weighting: model.weighting)
                         ? "Historical meter estimate."
                         : "Historical detector with a custom reference tone or weighting.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            heading("Measurement")
        }
        .pickerStyle(.menu)
        .disabled(model.isBusy)
    }

    private func numberField(_ label: String, id: String, text: Binding<String>, prompt: String = "") -> some View {
        LabeledContent {
            TextField(label, text: text, prompt: Text(prompt))
                .labelsHidden()
                .frame(width: 72)
                .accessibilityIdentifier("speedMeasurement." + id)
                .background {
                    BatchSplitControlAccess(id: "speedMeasurement." + id, label: label, control: .textField)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        } label: {
            Text(label)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let status = statusText {
                HStack(spacing: 8) {
                    if let duration = model.targetDuration, model.phase == .capturing {
                        ProgressView(value: min(model.elapsed, duration), total: duration)
                            .accessibilityLabel("Capture progress")
                            .frame(width: 100)
                    }
                    Text(status)
                        .foregroundStyle(model.failure == nil ? Color.secondary : Color.primary)
                        .font(.callout)
                        .accessibilityIdentifier("speedMeasurement.status")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    captureButtons
                    Spacer(minLength: 4)
                    exportButtons
                }
                VStack(alignment: .leading, spacing: 8) {
                    captureButtons
                    HStack {
                        Spacer(minLength: 0)
                        exportButtons
                    }
                }
            }
            .controlSize(.regular)
        }
        .frame(maxWidth: 740, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private var captureButtons: some View {
        HStack(spacing: 8) {
            Button("Start Live Reading") { model.start(timed: false, locale: locale) }
                .accessibilityIdentifier("speedMeasurement.monitor")
                .disabled(!model.canStart(timed: false, locale: locale))
            Button("Capture Sample") { model.start(timed: true, locale: locale) }
                .accessibilityIdentifier("speedMeasurement.capture")
                .disabled(!model.canStart(timed: true, locale: locale))
            Button(model.stopTitle, action: model.stop)
                .accessibilityIdentifier("speedMeasurement.stop")
                .disabled(!model.canStop)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var exportButtons: some View {
        HStack(spacing: 8) {
            Picker("Report format", selection: $model.format) {
                ForEach(SpeedReportFormat.allCases) { format in Text(format.rawValue).tag(format) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityIdentifier("speedMeasurement.format")
            .disabled(!model.canExport)
            Button("Export Report…") { model.export(from: NSApp.keyWindow) }
                .accessibilityIdentifier("speedMeasurement.export")
                .disabled(!model.canExport)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var statusText: String? {
        if let failure = model.failure { return failure }
        switch model.phase {
        case .idle: return model.status
        case .starting: return "Opening input…"
        case .monitoring: return "Reading live input."
        case .capturing: return "Capturing \(model.elapsed.formatted(.number.precision(.fractionLength(1)))) of \((model.targetDuration ?? 0).formatted()) seconds."
        case .analysing: return "Analysing the captured tone…"
        case .stopping: return "Stopping input…"
        case .exporting: return "Exporting report…"
        }
    }
}

private struct SpeedMeasurementSummary: View {
    let report: SpeedMeasurementReport

    var body: some View {
        let result = report.result
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text(report.source).font(.callout).foregroundStyle(.secondary)
                LabeledContent(report.detector.rawValue, value: report.detector.reading(result).map { percent($0) } ?? "Unavailable")
                    .font(.headline).monospacedDigit()
                Text("\(report.weighting.title) · \(report.reference.formatted()) Hz reference · \(result.duration.formatted()) s")
                    .font(.callout).foregroundStyle(.secondary)
                Divider()
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow {
                        LabeledContent("Unweighted RMS", value: percent(result.rmsPercent))
                        LabeledContent(report.weighting == .standard ? "Weighted RMS (WRMS)" : "Filtered RMS",
                                       value: percent(result.weightedRMSPercent))
                    }
                    GridRow {
                        LabeledContent("Wow RMS", value: percent(result.wowRMSPercent))
                        LabeledContent("Flutter RMS", value: percent(result.flutterRMSPercent))
                    }
                    GridRow {
                        LabeledContent("Filtered peak", value: percent(result.weightedPeakPercent))
                        LabeledContent("Filtered peak-to-peak", value: percent(result.weightedPeakToPeakPercent))
                    }
                    GridRow {
                        LabeledContent("Tone level", value: "\(result.toneLevelDBFS.formatted(.number.precision(.fractionLength(1)))) dBFS")
                        LabeledContent("Mean frequency", value: "\(result.frequency.formatted(.number.precision(.fractionLength(2)))) Hz")
                    }
                }.monospacedDigit()
                if result.clippedSampleCount > 0 {
                    Label("\(result.clippedSampleCount.formatted()) full-scale samples. Lower the input gain and capture again.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            heading("Last Sample")
        }
    }
}

private func heading(_ title: String) -> some View {
    Text(title).font(.headline).accessibilityAddTraits(.isHeader)
}

private func percent(_ value: Double, signed: Bool = false) -> String {
    (value / 100).formatted(.percent.precision(.fractionLength(3)).sign(strategy: signed ? .always(includingZero: false) : .automatic))
}
