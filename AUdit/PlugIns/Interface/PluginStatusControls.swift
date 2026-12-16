import SwiftUI

/// The editor preference is independent of local installation status. Keep
/// the reason an insert is unavailable in view while choosing a remedy.
struct PluginStatusControls: View {
    let item: PluginHealth.Record
    let local: Bool
    let retry: () -> Void
    let exclude: () -> Void

    var body: some View {
        LabeledContent("Status", value: item.state.rawValue).accessibilityElement(children: .combine)
        LabeledContent("Version", value: item.version.isEmpty ? "Unknown" : item.version)
        if !item.descriptor.manufacturer.isEmpty {
            LabeledContent("Manufacturer", value: item.descriptor.manufacturer)
        }
        if local, let path = item.descriptor.vstPath {
            LabeledContent("Bundle") { Text(path).textSelection(.enabled).truncationMode(.middle) }
        }
        if let message = item.failure {
            LabeledContent("Last failure") {
                Text(message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        if local {
            HStack {
                Button(item.state == .excluded ? "Enable and Retry" : "Retry This Plug-in", action: retry)
                    .accessibilityIdentifier("plugin.retry")
                Button("Disable on This Mac", action: exclude).disabled(item.state == .excluded)
                    .accessibilityIdentifier("plugin.disable")
            }
            Text("Playback skips unavailable inserts and keeps their settings. Stop and restart playback after changing availability.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Use AUdit Settings to change availability on this Mac.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
