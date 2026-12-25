public import Foundation
import RiverLibrary
import UniformTypeIdentifiers

public struct OpenedFile: Equatable, Sendable {
    public let url: URL
    public let isPDF: Bool

    @concurrent
    static func original(of entry: LibraryEntry, library: Library) async -> OpenedFile? {
        guard entry.kind == .file, let file = try? await library.files(of: entry.id).original else { return nil }
        return try? open(file)
    }

    static func open(_ file: FileInfo) throws -> OpenedFile? {
        guard case .local(let contents, _) = file.contents else { return nil }
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("river-files/\(file.id.rawValue)")
        let url = folder.appendingPathComponent(name(file.name))
        if !manager.fileExists(atPath: url.path) {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(UUID().uuidString)
            try manager.copyItem(at: contents, to: copy)
            try manager.setAttributes([.posixPermissions: 0o444], ofItemAtPath: copy.path)
            try manager.moveItem(at: copy, to: url)
        }
        return OpenedFile(url: url, isPDF: UTType(file.type)?.conforms(to: .pdf) == true)
    }

    private static func name(_ stored: String) -> String {
        let name = stored.replacingOccurrences(of: "/", with: ":")
        return name.isEmpty || name == "." || name == ".." ? "File" : name
    }
}
