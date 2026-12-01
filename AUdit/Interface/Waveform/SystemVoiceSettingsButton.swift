import AppKit
import SwiftUI

struct SystemVoiceSettingsButton: View {
    @Environment(\.openURL) private var openURL
    @State private var showingDirections = false

    // The Read & Speak link in Apple's Mac User Guide uses this pane identifier and anchor.
    static let readAndSpeak = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?TextToSpeech")!

    var body: some View {
        Button("Manage System Voices…") {
            // Show navigation directions when the system does not accept the direct pane
            // link.
            openURL(Self.readAndSpeak) { accepted in showingDirections = !accepted }
        }
        .accessibilityIdentifier("generator.speech.manageVoices")
        .helpTag("Open Read & Speak in System Settings. Use the Info button beside System voice to download or remove voices.")
        .alert("Manage system voices in System Settings", isPresented: $showingDirections) {
            if let settings = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
                Button("Open System Settings") { openURL(settings) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("In System Settings, choose Accessibility, then Read & Speak. Open the Info button beside System voice to download or remove voices.")
        }
    }
}
