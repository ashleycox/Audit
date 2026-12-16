import AppKit
import SwiftUI

@MainActor enum DictationInputPanel {
    static func choose(for editor: EditorSession, start: Bool) {
        let document = NSDocumentController.shared.documents.compactMap { $0 as? SoundDocument }.first { $0.session === editor }
        guard let parent = document?.windowForSheet ?? NSApp.mainWindow, parent.attachedSheet == nil else { return }
        let panel = NSPanel()
        panel.title = "Dictation Input"
        panel.contentViewController = ShortcutSurface.hosting(DictationInputFields(route: editor.dictation.route ?? RecordingPreferences.route(dictation: true, in: editor.defaults), start: start, rate: editor.clip.sampleRate, defaults: editor.defaults) {
            [weak parent, weak panel, weak editor] route in
            // Close the input picker before invoking dictation. Cancelling produces no route and
            // leaves the existing input choice alone.
            if let panel, let parent { parent.endSheet(panel) }
            guard let route, let editor else { return }
            editor.dictation.route = route
            if start { editor.dictation.start(in: editor) }
        })
        parent.beginSheet(panel)
    }
}

private struct DictationInputFields: View {
    @State var route: RecordingRoute?
    @State private var error: String?
    let start: Bool
    let rate: Double
    let defaults: UserDefaults
    let finish: (RecordingRoute?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Dictation Input").font(.title2.bold())
            RecordingRouteFields(route: $route, error: $error, prefersMicrophone: true)
            if let route {
                RecordingPathView(targets: [.init(name: "Dictation", route: route)], rate: rate, defaults: defaults)
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { finish(nil) }.keyboardShortcut(.cancelAction)
                Button(start ? "Start Dictation" : "Use Input") { finish(route) }.disabled(route == nil).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(minWidth: 360)
    }
}
