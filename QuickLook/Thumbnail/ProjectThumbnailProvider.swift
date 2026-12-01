import QuickLookThumbnailing

final class ProjectThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, (any Error)?) -> Void) {
        do {
            // The thumbnail uses only the package summary. Listening audio is optional and is
            // loaded by the interactive preview instead.
            let summary = try ProjectPreviewSummary.read(from: request.fileURL)
            let size = request.maximumSize
            handler(QLThumbnailReply(contextSize: size, drawing: { context in
                ProjectThumbnail.draw(summary, in: context, size: size)
            }), nil)
        } catch {
            handler(nil, error)
        }
    }
}
