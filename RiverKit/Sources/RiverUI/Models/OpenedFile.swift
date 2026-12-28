public import Foundation
import RiverLibrary
import UniformTypeIdentifiers

public struct OpenedFile: Equatable, Sendable {
    public let url: URL
    public let isPDF: Bool
    public let isBook: Bool

    @concurrent
    static func original(of entry: LibraryEntry, library: any NoteStore) async -> OpenedFile? {
        guard entry.kind == .file, let file = try? await library.files(of: entry.id).original else { return nil }
        return try? open(file)
    }

    static func open(_ file: FileInfo) throws -> OpenedFile? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("river-files")
        guard let url = try file.copy(in: folder) else { return nil }
        let type = UTType(file.type)
        return OpenedFile(url: url, isPDF: type?.conforms(to: .pdf) == true, isBook: type?.conforms(to: .epub) == true)
    }
}
