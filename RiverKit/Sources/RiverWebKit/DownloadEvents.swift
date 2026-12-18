import Foundation

final class DownloadEvents: NSObject, URLSessionDownloadDelegate {
    enum Outcome: Sendable {
        case downloaded, offline, transient, tooLarge, rejected

        static func classify(error: Error?, status: Int?, received: Int64, expected: Int64) -> Self {
            if received > DownloadedPage.limit || expected > DownloadedPage.limit { return .tooLarge }
            if let error = error as? URLError {
                switch error.code {
                case .notConnectedToInternet, .networkConnectionLost, .internationalRoamingOff, .dataNotAllowed, .callIsActive:
                    return .offline
                case .timedOut, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .backgroundSessionWasDisconnected:
                    return .transient
                case .dataLengthExceedsMaximum:
                    return .tooLarge
                default:
                    return .rejected
                }
            }
            guard error == nil, let status else { return .rejected }
            if status == 408 || status == 429 || (500...599).contains(status) { return .transient }
            return (200..<300).contains(status) ? .downloaded : .rejected
        }
    }

    enum Event: Sendable {
        case completed(UUID, Outcome)
        case finished
    }

    let directory: URL
    let events: AsyncStream<Event>.Continuation

    init(directory: URL, events: AsyncStream<Event>.Continuation) {
        self.directory = directory
        self.events = events
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > DownloadedPage.limit || totalBytesExpectedToWrite > DownloadedPage.limit {
            downloadTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let ticket = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)),
              let request = downloadTask.originalRequest?.url, let response = downloadTask.response as? HTTPURLResponse
        else { return }
        try? DownloadedPage.store(location, request: request, response: response, in: directory.appending(path: ticket.uuidString))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let ticket = task.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        let outcome = Outcome.classify(
            error: error, status: (task.response as? HTTPURLResponse)?.statusCode,
            received: task.countOfBytesReceived, expected: task.countOfBytesExpectedToReceive
        )
        events.yield(.completed(ticket, outcome))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        events.yield(.finished)
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) {
        events.finish()
    }
}
