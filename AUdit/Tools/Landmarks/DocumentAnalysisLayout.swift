import SwiftUI

/// Reserve the space needed by the nested editor *before* assigning columns
/// to tools. Individual panes used to fit in isolation but opening a second
/// pane could make the first replace the timeline entirely.
enum EditorPaneLayout {
    static let inspectorWidth: CGFloat = 307
    static let editorWidth: CGFloat = 560
    static let browserMinimum: CGFloat = 1080

    static func sideInspector(in size: CGSize) -> Bool {
        size.width >= editorWidth + inspectorWidth + 1 && size.height >= 380
    }

    /// A nil result requests the compact strip below the document. A saved
    /// placement remains unchanged when the window temporarily shrinks.
    static func analysisWidth(in size: CGSize, inspector: Bool, browser: Bool) -> CGFloat? {
        guard size.height >= 400 else { return nil }
        let timeline = editorWidth + (inspector ? inspectorWidth + 1 : 0)
        let reserved = browser ? max(browserMinimum, timeline + 501) : timeline
        let available = size.width - reserved
        guard available >= 284 else { return nil }
        return min(352, available, max(284, size.width * 0.3))
    }
}

struct DocumentAnalysisLayout<Editor: View>: View {
    weak var document: NSDocument?
    @ViewBuilder var editor: () -> Editor
    @AppStorage(WaveformWindowLayout.analysis) private var analysis = false
    @AppStorage("analysis.paneBelowEditor") private var belowEditor = false

    var body: some View {
        let lane = AnalysisWindows.findingsLaneModel(document)
        GeometryReader { geometry in
            let timeline = document?.activeTimeline
            let panels = timeline?.panels ?? (document as? SoundDocument)?.session?.panels
            let width = belowEditor ? nil : EditorPaneLayout.analysisWidth(in: geometry.size,
                inspector: panels?.inspector == .beside, browser: timeline?.browser.visible == true)
            let side = width != nil
            let singleLine = !side && geometry.size.height < 370
            let layout = side ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                editor().frame(maxWidth: .infinity, maxHeight: .infinity)
                // Use the workspace owned by the open document so inline analysis and the separate
                // browser share findings and selection.
                if let model = AnalysisWindows.openPaneModel(document) {
                    DocumentAnalysisPane(model: model, compact: !side, singleLine: singleLine)
                        .frame(width: width)
                        .frame(height: side ? nil : singleLine ? 32 : 66)
                        .overlay(alignment: side ? .leading : .top) {
                            Rectangle().fill(.separator).frame(width: side ? 1 : nil, height: side ? nil : 1)
                                .accessibilityHidden(true)
                        }
                }
            }
        }
        // A named layout or an explicit Settings change applies to either
        // editor. A transient pane toggle never rewrites that preference.
        .onChange(of: analysis) {
            if let document, AnalysisWindows.paneIsOpen(document) != analysis {
                if analysis { document.analysisPresentation?.pane = AnalysisWindows.model(document) }
                else { AnalysisWindows.perform(.toggleAnalysisPane, document: document) }
            }
        }
        .onChange(of: lane?.key) { lane?.synchronize() }
    }
}
