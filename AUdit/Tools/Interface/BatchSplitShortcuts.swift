enum BatchSplitShortcuts {
    static let scope = "Batch Split Audio"
    // Use separate scopes for the nested sheets so their shortcuts resolve to controls in the
    // active modal surface.
    static let confirmationScope = "Batch Split Audio Trash Confirmation"
    static let namesScope = "Batch Split Audio Output Names"
    static let moveCutScope = "Batch Split Audio Move Cut"

    static let targets: Set<ShortcutTarget> = Set([
        ("inputs", "Input files", "Focus"),
        ("addFiles", "Add Files…", "Activate"),
        ("addFolder", "Add Folder…", "Activate"),
        ("remove", "Remove", "Activate"),
        ("subfolders", "Include subfolders", "Activate"),
        ("byCount", "Number of pieces", "Activate"),
        ("byDuration", "Fixed duration", "Activate"),
        ("byCues", "Existing markers", "Activate"),
        ("count", "Pieces per file", "Focus"),
        ("duration", "Seconds per piece", "Focus"),
        ("snap", "Snap cuts to silence", "Activate"),
        ("searchSeconds", "Maximum shift (seconds)", "Focus"),
        ("names", "Output Names…", "Activate"),
        ("trash", "Move originals to the Trash", "Activate"),
        ("preview", "Preview Batch", "Activate"),
        ("previewFiles", "Preview files", "Focus"),
        ("previewCuts", "Proposed cuts", "Focus"),
        ("listen", "Listen to Cut", "Activate"),
        ("stopListening", "Stop Listening", "Activate"),
        ("moveCut", "Move Cut…", "Activate"),
        ("start", "Split to Folder…", "Activate"),
        ("cancel", "Cancel", "Activate"),
        ("results", "Results", "Focus"),
        ("retryFailed", "Retry Failed Files", "Activate"),
        ("reveal", "Show Parts in Finder", "Activate"),
        ("back", "Back to Setup", "Activate")
    ].map {
        ShortcutTarget(kind: "control", context: scope, name: "batchSplit." + $0.0, action: $0.2, label: $0.1)
    }).union([
        ShortcutTarget(kind: "control", context: confirmationScope, name: "batchSplit.cancelTrash", action: "Activate", label: "Cancel"),
        ShortcutTarget(kind: "control", context: confirmationScope, name: "batchSplit.confirmTrash", action: "Activate", label: "Split and Move Originals")
    ]).union([
        ShortcutTarget(kind: "control", context: namesScope, name: "batchSplit.folderSuffix", action: "Focus", label: "Folder suffix"),
        ShortcutTarget(kind: "control", context: namesScope, name: "batchSplit.piecePrefix", action: "Focus", label: "Piece prefix"),
        ShortcutTarget(kind: "control", context: namesScope, name: "batchSplit.cancelNames", action: "Activate", label: "Cancel"),
        ShortcutTarget(kind: "control", context: namesScope, name: "batchSplit.applyNames", action: "Activate", label: "Apply Names")
    ]).union([
        ShortcutTarget(kind: "control", context: moveCutScope, name: "batchSplit.cutFrames", action: "Activate", label: "Sample frames"),
        ShortcutTarget(kind: "control", context: moveCutScope, name: "batchSplit.cutSeconds", action: "Activate", label: "Seconds"),
        ShortcutTarget(kind: "control", context: moveCutScope, name: "batchSplit.cutPosition", action: "Focus", label: "Cut position"),
        ShortcutTarget(kind: "control", context: moveCutScope, name: "batchSplit.cancelMove", action: "Activate", label: "Cancel"),
        ShortcutTarget(kind: "control", context: moveCutScope, name: "batchSplit.applyMove", action: "Activate", label: "Move Cut")
    ])
}
