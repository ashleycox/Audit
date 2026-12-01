import Foundation

struct SpeedMeasurementReport: Sendable {
    let date: Date
    let source: String
    let reference: Double
    let nominalRPM: Double?
    let detector: SpeedDetector
    let weighting: SpeedMeasurement.Weighting
    let result: SpeedMeasurement.Result

    var rpm: Double? { nominalRPM.map { $0 * (result.frequency / reference) } }

    @concurrent func write(to url: URL, format: SpeedReportFormat) async throws {
        let report = try contents(format: format)
        try Task.checkCancellation()
        try Data(report.utf8).write(to: url, options: .atomic)
    }

    func contents(format: SpeedReportFormat) throws -> String {
        let headings = ["Time (s)", "Frequency (Hz)", "Unweighted deviation (%)", "Filtered deviation (%)"]
        switch format {
        case .html:
            var output = """
            <!doctype html>
            <html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
            <title>Speed and Wow &amp; Flutter Report</title>
            <style>
            body { color-scheme: light dark; font: 1rem system-ui; max-width: 66rem; margin: 2rem auto; padding: 0 1rem; }
            table { width: 100%; border-collapse: collapse; margin-block: 1rem; font-variant-numeric: tabular-nums; }
            caption, th, td { text-align: start; padding: .4rem; }
            caption { font-weight: bold; }
            tbody tr { border-top: 1px solid GrayText; }
            .scroll { overflow-x: auto; }
            </style>
            <h1>Speed and Wow &amp; Flutter Report</h1>
            <p>Historical meter readings are software estimates. Deviation is measured relative to the mean carrier.
            A full-scale sample count above zero indicates possible clipping.</p>
            <table><caption>Measurement summary</caption><tbody>

            """
            for (key, value) in summary {
                output += "<tr><th scope=\"row\">\(Self.html(key))</th><td>\(Self.html(value))</td></tr>\n"
            }
            output += "</tbody></table>\n<div class=\"scroll\"><table><caption>Frequency and deviation over time</caption><thead><tr>"
            output += headings.map { "<th scope=\"col\">\(Self.html($0))</th>" }.joined()
            output += "</tr></thead><tbody>\n"
            for (index, reading) in result.readings.enumerated() {
                if index.isMultiple(of: 1024) { try Task.checkCancellation() }
                output += "<tr>" + Self.fields(reading).map { "<td>\($0)</td>" }.joined() + "</tr>\n"
            }
            output += "</tbody></table></div></html>\n"
            return output
        // Keep CSV frame times and measurements as data for other programs. Periodic cancellation
        // checks also make large report exports interruptible.
        case .csv:
            var output = Self.csvRow(["Section", "Item", "Value"] + headings)
            for (key, value) in summary {
                output += Self.csvRow(["Summary", key, value, "", "", "", ""])
            }
            for (index, reading) in result.readings.enumerated() {
                if index.isMultiple(of: 1024) { try Task.checkCancellation() }
                output += Self.csvRow(["Reading", "", ""] + Self.fields(reading))
            }
            return output
        }
    }

    private var summary: [(String, String)] {
        var values = [
            ("Capture requested (UTC)", date.ISO8601Format()),
            ("Input", source),
            ("Sample rate (Hz)", String(result.sampleRate)),
            ("Captured duration (s)", String(result.duration)),
            ("Analysed duration (s)", String(result.analysisDuration)),
            ("Reference tone (Hz)", String(reference)),
            ("Mean frequency (Hz)", String(result.frequency)),
            ("Speed error (%)", String(result.speedErrorPercent)),
            ("Measurement method", detector.rawValue),
            ("Weighting", weighting.title),
            ("Modulation bandwidth upper limit (Hz)", String(result.modulationBandwidth)),
            ("Selected method result (%)", detector.reading(result).map { String($0) } ?? "Unavailable"),
            ("Historical meter estimate", detector.reference == nil ? "No" : "Yes"),
            ("Filtered RMS (%)", String(result.weightedRMSPercent)),
            ("Filtered peak (%)", String(result.weightedPeakPercent)),
            ("Filtered peak-to-peak (%)", String(result.weightedPeakToPeakPercent)),
            ("Unweighted RMS (%)", String(result.rmsPercent)),
            ("Unweighted peak (%)", String(result.peakPercent)),
            ("Unweighted peak-to-peak (%)", String(result.peakToPeakPercent)),
            ("Wow RMS (%)", String(result.wowRMSPercent)),
            ("Flutter RMS (%)", String(result.flutterRMSPercent)),
            ("Tone level (dBFS)", String(result.toneLevelDBFS)),
            ("Full-scale samples", String(result.clippedSampleCount))
        ]
        if let nominalRPM, let rpm {
            values += [("Nominal speed (RPM)", String(nominalRPM)), ("Measured speed (RPM)", String(rpm))]
        }
        return values
    }

    private static func fields(_ reading: SpeedMeasurement.Reading) -> [String] {
        [String(reading.time), String(reading.frequency), String(reading.deviationPercent), String(reading.weightedDeviationPercent)]
    }

    private static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func csvRow(_ fields: [String]) -> String {
        fields.map { field in
            guard field.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return field }
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",") + "\r\n"
    }
}
