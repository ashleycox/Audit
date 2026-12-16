import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class TimelineLaneInteraction {
    struct Placement: Equatable {
        let track: UUID
        let frame: Int
        let name: String
    }

    var clipPlacement: (UUID, TimelineClipDragPreview)?
    var movePlan: TimelineMovePlan?
    var blockedMove: String?
    var filePlacement: Placement?
    @ObservationIgnored private let responders = NSHashTable<LaneResponder>.weakObjects()

    func add(_ responder: LaneResponder) { responders.add(responder) }
    func remove(_ responder: LaneResponder) { responders.remove(responder) }

    func lane(at point: CGPoint, from source: LaneResponder) -> LaneResponder? {
        guard let window = source.window else { return source }
        return responders.allObjects.first { lane in
            // Resolve a drag destination among visible lane responders belonging to the same
            // document window.
            guard lane.window === window, !lane.isHiddenOrHasHiddenAncestor else { return false }
            let local = lane.convert(point, from: nil)
            let row = lane.bounds.intersection(lane.visibleRect)
            return !row.isEmpty && local.y >= row.minY && local.y < row.maxY
        }
    }

    static func audioFiles(in pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { url in
            url.isFileURL && UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true
        }
    }
}

struct TimelineEmptyDropView: View {
    let session: TimelineSession
    @State private var fileCount = 0

    var body: some View {
        let label = fileCount == 1 ? "Drop to Add Track" : "Drop to Add \(fileCount.formatted()) Tracks"
        ZStack {
            // The drop destination stays alive when a drag changes the
            // message. Buttons sit above it for ordinary pointer events.
            DropTarget(session: session) { fileCount = $0 }
            if fileCount == 0 {
                EmptyEditorActions(context: .project(session))
            } else {
                Label(label + " at 0:00", systemImage: "waveform.badge.plus")
                    .font(.headline).allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if fileCount > 0 { Color.accentColor.opacity(0.12) } }
    }

    private struct DropTarget: NSViewRepresentable {
        let session: TimelineSession
        let update: (Int) -> Void

        func makeNSView(context: Context) -> DropResponder {
            let view = DropResponder()
            view.setAccessibilityElement(false)
            view.registerForDraggedTypes([.fileURL])
            return view
        }

        func updateNSView(_ view: DropResponder, context: Context) {
            view.session = session
            view.preview = update
        }
    }

    private final class DropResponder: NSView {
        weak var session: TimelineSession?
        var preview: ((Int) -> Void)?

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            let count = files(from: sender).count
            preview?(count)
            return count > 0 ? .copy : []
        }

        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) { preview?(0) }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            defer { preview?(0) }
            let urls = files(from: sender)
            guard let session, !urls.isEmpty else { return false }
            session.importFiles(urls, at: 0)
            return true
        }

        private func files(from sender: any NSDraggingInfo) -> [URL] {
            guard let session, session.clipPlacementAvailable, session.project.tracks.isEmpty,
                  sender.draggingSourceOperationMask.contains(.copy) else { return [] }
            return TimelineLaneInteraction.audioFiles(in: sender.draggingPasteboard)
        }
    }
}
