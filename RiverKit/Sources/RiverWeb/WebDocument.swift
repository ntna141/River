import Foundation
import RiverLibrary
import UniformTypeIdentifiers

public struct WebDocument: Sendable {
    public let url: URL
    public let markdown: String
    public let attachments: [Attachment]
    let hasContent: Bool
    let directory: URL?

    @discardableResult
    public func save(in library: Library, notes: String = "") async throws -> Item.ID {
        try await save(in: library, notes: notes, completing: nil)
    }

    func save(in library: Library, notes: String, tags: [String] = [], completing job: ImportJob?) async throws -> Item.ID {
        if let pdf = attachments.first(where: { $0.type == UTType.pdf.identifier }), let contents = pdf.contents {
            return try await FileImport.store(
                contents, named: pdf.name, title: Titled(markdown).title, in: library, source: .link(url), notes: notes, tags: Set(tags),
                at: job?.created ?? Date(), completing: job
            )
        }
        var files = attachments
        var temporary: URL?
        defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
        let primary: Attachment
        if let index = files.primaryImageIndex(for: .link, { ($0.name, $0.type) }) {
            primary = files.remove(at: index)
        } else if files.isEmpty {
            let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            temporary = file
            try markdown.write(to: file, atomically: true, encoding: .utf8)
            primary = Attachment(name: "page.md", type: "net.daringfireball.markdown", contents: file)
        } else {
            primary = files.removeFirst()
        }
        return try await library.add(
            .unembedded(markdown), kind: .link, title: Titled(markdown).title, notes: notes,
            source: .link(url), tags: Set(tags), at: job?.created ?? Date(), attaching: primary, additionalAttachments: files, completing: job
        ).item
    }

    public func removeTemporaryFiles() {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }
}
