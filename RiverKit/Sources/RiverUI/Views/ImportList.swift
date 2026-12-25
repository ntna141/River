import Observation
import RiverDesign
import RiverLibrary
import SwiftUI

extension EnvironmentValues {
    @Entry public var importQueue: ImportQueue? = nil
}

@MainActor @Observable
public final class ImportList {
    public private(set) var jobs: [ImportQueue.Job] = []
    public private(set) var problem: String?

    public init() {}

    public func watch(_ queue: ImportQueue?) async {
        guard let queue else { return }
        for await _ in await queue.updates() {
            do {
                jobs = try await queue.jobs()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    fileprivate func change(_ update: @escaping () async throws -> Void) {
        Task {
            problem = nil
            do {
                try await update()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

public struct ImportRows: View {
    private let list: ImportList
    private let queue: ImportQueue

    public init(_ list: ImportList, queue: ImportQueue) {
        self.list = list
        self.queue = queue
    }

    public var body: some View {
        SettingsGroup("Imports", note: list.problem) {
            ForEach(list.jobs) { job in
                SettingsRow(
                    job.url?.host() ?? job.url?.absoluteString ?? job.name ?? "Shared image", status: status(of: job),
                    symbol: job.url != nil ? "link" : job.name == nil ? "photo" : "doc"
                ) {
                    HStack {
                        if job.failed {
                            Button("Retry") { list.change { try await queue.retry(job.id) } }
                                .buttonStyle(.raised)
                        }
                        Button("Cancel", systemImage: "xmark") { list.change { try await queue.cancel(job.id) } }
                            .buttonStyle(.icon)
                    }
                }
            }
        }
    }

    private func status(of job: ImportQueue.Job) -> String {
        switch job.status {
        case .pending: "Waiting to import"
        case .downloading: "Downloading…"
        case .processing: job.url == nil ? "Importing…" : "Saving page…"
        case .waitingForForeground: "Waiting for River to be active"
        case .failed: job.url == nil ? "Import failed" : "Download failed"
        }
    }
}
