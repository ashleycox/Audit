import AppKit

extension SoundDocument {
    /// Keep the document's real display name intact for Save As, Finder,
    /// application menus and recovery. The subtitle follows undo and redo.
    func updateRackSubtitle() {
        let subtitle: String
        if let session, let rack = session.clip.rack {
            subtitle = rack.plan.bypassed ? "Local rack · bypassed" : rack.plan.frozen ? "Local rack · frozen" : "Local rack"
        } else if session != nil && unavailableRack.withLock({ $0 != nil }) {
            subtitle = "Rack original unavailable · File Information"
        } else { subtitle = "" }
        for controller in windowControllers { controller.window?.subtitle = subtitle }
    }
}
