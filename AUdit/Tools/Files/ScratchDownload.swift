import Darwin
import Foundation
import Synchronization

/// Write received packets straight to the working volume. URLSession's download task
/// would first write the entire response in its own temporary directory.
final class ScratchDownload: NSObject, URLSessionDataDelegate {
    private struct State {
        var completion: CheckedContinuation<HTTPURLResponse, any Error>?
        var error: (any Error)?
    }
    private let state = Mutex(State())
    private let output: FileHandle

    private init(output: FileHandle) { self.output = output }

    static func receive(_ url: URL, into destination: URL, configuration: URLSessionConfiguration) async throws -> HTTPURLResponse {
        try Task.checkCancellation()
        let fd = open(destination.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let receiver = ScratchDownload(output: output)
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: nil)
        let task = session.dataTask(with: url)
        defer { session.invalidateAndCancel() }
        do {
            let response = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { completion in
                    receiver.state.withLock { $0.completion = completion }
                    task.resume()
                    if Task.isCancelled { task.cancel() }
                }
            } onCancel: {
                // A cancellation before registration is picked up immediately after resume().
                // Cancel a URL session task registered after the Swift task has already completed
                // its cancellation path.
                if receiver.state.withLock({ $0.completion != nil }) { task.cancel() }
            }
            try Task.checkCancellation()
            try output.close()
            return response
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: destination)
            try Task.checkCancellation()
            throw error
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        // Reject HTTP error bodies before writing them as an audio payload. Propagate the status
        // through the download's shared completion state.
        guard let reply = response as? HTTPURLResponse, (200..<300).contains(reply.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            state.withLock { $0.error = ToolFailure.problem("The server did not return an audio file (HTTP " + String(status) + ").") }
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try output.write(contentsOf: data) }
        catch {
            state.withLock { if $0.error == nil { $0.error = error } }
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        state.withLock { state in
            defer { state.completion = nil }
            if let error = state.error ?? error { state.completion?.resume(throwing: error) }
            else if let reply = task.response as? HTTPURLResponse { state.completion?.resume(returning: reply) }
            else { state.completion?.resume(throwing: URLError(.badServerResponse)) }
        }
    }
}
