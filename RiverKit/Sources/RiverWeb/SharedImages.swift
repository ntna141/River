import Foundation
import RiverLibrary
import UniformTypeIdentifiers

public struct SharedImages {
    private let images: [(provider: NSItemProvider, type: String)]

    public var count: Int { images.count }

    public init?(_ items: [NSExtensionItem]) {
        images = items.flatMap { $0.attachments ?? [] }.compactMap { provider in
            guard let type = provider.registeredTypeIdentifiers.first(where: {
                UTType($0)?.conforms(to: .image) == true
            }) else { return nil }
            return (provider, type)
        }
        if images.isEmpty { return nil }
    }

    public nonisolated(nonsending) func enqueue(in queue: ImportQueue, notes: String, tags: [String] = []) async throws -> Int {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var files: [URL] = []
        for (provider, type) in images {
            try Task.checkCancellation()
            let file = directory.appending(path: UUID().uuidString)
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                    continuation.resume(with: Result {
                        guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                        try FileManager.default.copyItem(at: url, to: file)
                    })
                }
            }
            files.append(file)
        }
        try Task.checkCancellation()
        return try await queue.enqueueImages(files, notes: notes, tags: tags)
    }
}
