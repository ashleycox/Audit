import AppKit
import QuickLookUI
import SwiftUI

final class ProjectPreviewController: NSViewController, QLPreviewingController {
    private var player: ProjectPreviewPlayer?

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 440, height: 380))
        preferredContentSize = view.frame.size
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let summary = try await ProjectPreviewSummary.preview(at: url)
        // Quick Look may abandon a request while its summary loads. Check it before replacing the
        // active preview and its player.
        try Task.checkCancellation()
        let player = ProjectPreviewPlayer(audio: summary.listeningAudio)
        self.player?.stop()
        self.player = player
        let content = NSHostingView(rootView: ProjectPreviewView(summary: summary, player: player))
        content.frame = view.bounds
        content.autoresizingMask = [.width, .height]
        view.subviews = [content]
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        player?.stop()
    }
}
