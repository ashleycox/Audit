import AppKit

/// Virtual text children describe the custom-drawn waveform without adding visual controls.
@MainActor final class WaveformAccessibility {
    private struct Details: Equatable {
        let overview: Bool
        let frames: Int
        let rate: Double
        let precision: Int
        let activityDB: Int
        let units: String
        let visible: Range<Int>
        let selection: Range<Int>
        let channelCount: Int
        let channelScope: String
        let signals: [WaveformPeaks.Signal]?

        func time(_ frame: Int) -> String {
            EditorTime.spoken(frame, rate: rate, units: units, precision: precision)
        }

        var readings: [(String, String)] {
            guard frames > 0 else { return [("empty", "Empty sound. No audio frames.")] }
            var result: [(String, String)] = []
            if overview {
                let format = channelCount == 1 ? "Mono" : channelCount == 2 ? "Stereo" : "\(channelCount) channels"
                result.append(("duration", "Duration, \(time(frames)). \(format), \(rate.formatted()) hertz."))
            }
            result.append(("view", "Visible range, \(time(visible.lowerBound)) to \(time(visible.upperBound))."))
            if !overview {
                result.append(("position", "")) // Updated separately during playback.
                let description = selection.isEmpty ? "No selection." :
                    "Selection, \(time(selection.lowerBound)) to \(time(selection.upperBound)). Length, \(time(selection.count))."
                result.append(("selection", description))
                result.append(("scope", "Editing channels, \(channelScope)."))
            }
            guard let signals else {
                result.append(("activity", "Measuring the waveform."))
                if overview { result.append(("peak", "Measuring the file peak.")) }
                else {
                    for channel in 0..<channelCount {
                        result.append(("peak\(channel)", "Measuring the peak for channel \(channel + 1)."))
                    }
                }
                return result
            }

            let hasInvalidSamples = signals.contains(where: \.hasNonfiniteSamples)
            let threshold = activityDB.formatted().replacingOccurrences(of: "-", with: "−")
            let activity: String
            if let first = signals.compactMap(\.firstAboveThreshold).min(),
               let last = signals.compactMap(\.lastAboveThreshold).max() {
                activity = "First sample above \(threshold) dBFS at \(time(first)). Last at \(time(last))."
            } else if signals.allSatisfy({ $0.peak == 0 }) && !hasInvalidSamples {
                activity = "Digital silence."
            } else {
                activity = "No finite samples above \(threshold) dBFS."
            }
            result.append(("activity", activity + (hasInvalidSamples ? " Nonfinite samples were skipped." : "")))

            if overview {
                let loudest = signals.enumerated().max { left, right in
                    if left.element.peak == right.element.peak { return left.element.peakFrame > right.element.peakFrame }
                    return left.element.peak < right.element.peak
                }
                if let loudest { result.append(("peak", peak(loudest.element, channel: loudest.offset))) }
            } else {
                for (channel, signal) in signals.enumerated() {
                    result.append(("peak\(channel)", peak(signal, channel: channel)))
                }
            }
            return result
        }

        private func peak(_ signal: WaveformPeaks.Signal, channel: Int) -> String {
            let name: String
            switch channelCount {
            case 1: name = "Mono"
            case 2: name = channel == 0 ? "Left" : "Right"
            default: name = "Channel \(channel + 1)"
            }
            if signal.peak == 0 {
                return signal.hasNonfiniteSamples ? "\(name), no nonzero finite samples." : "\(name), digital silence."
            }
            let level = (20 * log10(signal.peak)).formatted(.number.precision(.fractionLength(1)))
            return "\(name) peak, \(level) dBFS at \(time(signal.peakFrame))."
        }
    }

    private var elements: [String: NSAccessibilityElement] = [:]
    // Separate playhead-only updates from other description changes. Keeping unchanged
    // accessibility objects stable reduces churn while the playhead moves.
    private var previousDetails: Details?
    private var previousPosition: Int?

    // Keep virtual accessibility elements keyed by their role across changes. Update the
    // playhead independently so routine playback need not rebuild the descriptive elements.
    func update(_ view: WaveformInput, session: EditorSession, overview: Bool, units: String, signals: [WaveformPeaks.Signal]?, precision: Int = 3, activityDB: Int = -60) {
        let details = Details(overview: overview, frames: session.clip.frameCount, rate: session.clip.sampleRate,
                              precision: precision, activityDB: activityDB, units: units, visible: session.visibleRange, selection: session.selection,
                              channelCount: session.clip.channelCount, channelScope: session.channelSummary, signals: signals)
        let detailsChanged = previousDetails != details
        if detailsChanged {
            previousDetails = details
            let readings = details.readings
            var updated: [String: NSAccessibilityElement] = [:]
            var order: [NSAccessibilityElement] = []
            for (key, text) in readings {
                let element = elements[key] ?? NSAccessibilityElement()
                if elements[key] == nil {
                    element.setAccessibilityRole(.staticText)
                    element.setAccessibilityParent(view)
                    element.setAccessibilityIdentifier((overview ? "fullFileOverview" : "waveformEditor") + "." + key)
                }
                if key != "position", (element.accessibilityValue() as? String) != text {
                    element.setAccessibilityValue(text)
                    if elements[key] != nil { NSAccessibility.post(element: element, notification: .valueChanged) }
                }
                updated[key] = element
                order.append(element)
            }
            let childrenChanged = elements.keys != updated.keys
            elements = updated
            if childrenChanged {
                view.setAccessibilityChildren(order)
                NSAccessibility.post(element: view, notification: .layoutChanged)
            }
        }
        if detailsChanged || previousPosition != session.position {
            previousPosition = session.position
            elements["position"]?.setAccessibilityValue("Playhead, \(details.time(session.position)).")
        }
        if detailsChanged { resize(to: view.bounds) }
    }

    func resize(to bounds: NSRect) {
        for child in elements.values { child.setAccessibilityFrameInParentSpace(bounds) }
    }
}
