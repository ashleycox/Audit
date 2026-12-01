import SwiftUI

struct DocumentAnalysisLayout<Editor: View>: View {
    weak var document: NSDocument?
    @ViewBuilder var editor: () -> Editor
    @AppStorage("analysis.paneBelowEditor") private var belowEditor = false

    var body: some View {
        let lane = AnalysisWindows.findingsLaneModel(document)
        GeometryReader { geometry in
            let side = !belowEditor && geometry.size.width >= 820 && geometry.size.height >= 400
            let layout = side ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                editor().frame(maxWidth: .infinity, maxHeight: .infinity)
                // Use the workspace owned by the open document so inline analysis and the separate
                // browser share findings and selection.
                if let model = AnalysisWindows.openPaneModel(document) {
                    DocumentAnalysisPane(model: model, compact: !side)
                        .frame(width: side ? min(352, max(284, geometry.size.width * 0.3)) : nil)
                        .frame(height: side ? nil : 66)
                        .overlay(alignment: side ? .leading : .top) {
                            Rectangle().fill(.separator).frame(width: side ? 1 : nil, height: side ? nil : 1)
                                .accessibilityHidden(true)
                        }
                }
            }
        }
        .onChange(of: lane?.key) { lane?.synchronize() }
    }
}
