import AppKit

/// Offer more room for optional controls when the sheet still has its
/// default size. After a manual resize, keep that size and let the form
/// scroll. This avoids a jump on every stepper tick or format change.
struct SheetDimensions {
    let compact: NSSize
    let expanded: NSSize

    @MainActor func resize(_ sheet: NSWindow?, expanded showMore: Bool) {
        guard let sheet, !sheet.inLiveResize, let current = sheet.contentView?.bounds.size else { return }
        let previous = showMore ? compact : expanded
        guard abs(current.width - previous.width) < 1, abs(current.height - previous.height) < 1 else { return }
        var next = showMore ? expanded : compact
        // Leave the document's title bar and the sheet buttons on screen.
        if let available = sheet.screen?.visibleFrame, let owner = sheet.sheetParent {
            let height = min(owner.frame.maxY, available.maxY) - available.minY - 96
            next.height = min(next.height, max(compact.height, height))
            next.width = min(next.width, max(compact.width, available.width - 48))
        }
        sheet.setContentSize(next)
    }
}
