import SwiftUI

struct TimelineBrowserLayout<Editor: View>: View {
    let session: TimelineSession
    @ViewBuilder var editor: () -> Editor

    var body: some View {
        BrowserLayoutContent(session: session, editor: editor)
            .defaultAppStorage(session.defaults)
    }
}

private struct BrowserLayoutContent<Editor: View>: View {
    let session: TimelineSession
    @ViewBuilder var editor: () -> Editor
    @AppStorage(TimelineBrowserState.sideBySideKey) private var browserBesideEditor = true

    var body: some View {
        GeometryReader { geometry in
            let beside = session.browser.visible && browserBesideEditor && geometry.size.width >= EditorPaneLayout.browserMinimum && geometry.size.height >= 360
            HStack(spacing: 0) {
                // Keep the user's side-by-side choice through a narrow resize.
                // The compact browser returns to the editor when dismissed.
                if !session.browser.visible || beside {
                    editor().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if session.browser.visible {
                    if beside { Divider() }
                    TimelineBrowser(session: session, browser: session.browser)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .frame(width: beside ? min(500, geometry.size.width * 0.43) : nil)
                        .background(Color(nsColor: .windowBackgroundColor))
                }
            }
            .onChange(of: session.keyboardFocusRequest) { _, request in
                // A full-width browser has no mounted lanes to consume a
                // jump from the mixer or Run Command. Preserve the request
                // while the editor remounts. A side-by-side browser can stay.
                if request != nil, session.browser.visible, !beside {
                    session.closeBrowser(restoreEditorFocus: false)
                }
            }
        }
        .onChange(of: session.captureStarting || session.recording || session.checkingInputs) { _, active in
            if active { session.closeBrowser() }
        }
    }
}
