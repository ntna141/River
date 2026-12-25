import Foundation
import RiverLibrary
import UniformTypeIdentifiers

public struct SharedFiles {
    private let files: [(provider: NSItemProvider, type: String)]

    public let areImages: Bool
    public var count: Int { files.count }
    public var name: String? { count == 1 ? files[0].provider.suggestedName : nil }

    public init?(_ items: [NSExtensionItem]) {
        files = items.flatMap { $0.attachments ?? [] }.compactMap { provider in Self.type(of: provider).map { (provider, $0) } }
        if files.isEmpty { return nil }
        areImages = files.allSatisfy { UTType($0.type)?.conforms(to: .image) == true }
    }

    private static func type(of provider: NSItemProvider) -> String? {
        let types = provider.registeredTypeIdentifiers.compactMap { name in UTType(name).map { (name: name, type: $0) } }
        if let image = types.first(where: { $0.type.conforms(to: .image) }) { return image.name }
        let isNamed = provider.suggestedName != nil || types.contains { $0.type.conforms(to: .fileURL) }
        return types.first { _, type in
            type.conforms(to: .data) && !type.conforms(to: .url) && !type.conforms(to: .propertyList) && (isNamed || !type.conforms(to: .text))
        }?.name
    }

    public nonisolated(nonsending) func enqueue(in queue: ImportQueue, notes: String, tags: [String] = []) async throws -> Int {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var originals: [ImportQueue.Original] = []
        for (provider, type) in files {
            try Task.checkCancellation()
            let folder = directory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let original = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ImportQueue.Original, Error>) in
                provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                    continuation.resume(with: Result {
                        guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                        let file = folder.appending(path: "original")
                        try FileManager.default.copyItem(at: url, to: file)
                        return ImportQueue.Original(file: file, name: url.lastPathComponent)
                    })
                }
            }
            originals.append(original)
        }
        try Task.checkCancellation()
        return try await queue.enqueueFiles(originals, notes: notes, tags: tags).count
    }
}
