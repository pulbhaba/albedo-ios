import AlbedoKit
import Foundation

/// Sends a request's body as an upload and reports how much was sent.
/// Cancelling the calling task cancels the upload.
struct ProgressUploadTransport: HTTPTransport {
    let progress: @Sendable (Double) -> Void

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var upload = request
        let body = upload.httpBody ?? Data()
        upload.httpBody = nil
        let delegate = UploadProgressDelegate(progress: progress)
        let (data, response) = try await URLSession.shared.upload(for: upload, from: body, delegate: delegate)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    let progress: @Sendable (Double) -> Void

    init(progress: @escaping @Sendable (Double) -> Void) {
        self.progress = progress
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        progress(min(1, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }
}
