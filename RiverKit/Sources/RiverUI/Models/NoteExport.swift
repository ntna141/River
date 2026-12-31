import CoreGraphics
import Foundation
import ImageIO
import RiverEditor
import RiverLibrary
import UniformTypeIdentifiers

struct NoteExport {
    let title: String
    let body: String
    let item: Item.ID?
    let cover: String?
    let store: any NoteStore

    @MainActor
    func pdf() async throws -> ExportedFiles {
        let pictures = try await pictures()
        let note = EditorNote(
            images: pictures.mapValues(\.image), cover: missingCover(in: pictures), title: title, text: body, loadImage: loader(for: pictures)
        )
        let data = try await EditorPDF.make(note)
        return try ExportedFiles(name: name, contents: [("\(name).pdf", data)])
    }

    func markdown() async throws -> ExportedFiles {
        let pictures = try await pictures()
        var body = body
        if let cover = missingCover(in: pictures) {
            body = NotePicture.line(of: cover) + "\n\n" + body
        }
        let load = loader(for: pictures)
        var contents = [("\(name).md", Data(Titled(title: title, body: body).text.utf8))]
        for picture in pictures.keys.sorted() where Self.shows(picture, in: body) {
            guard let found = await load(picture, ShareContent.Picture.longestSide) else { throw CocoaError(.fileReadNoSuchFile) }
            contents.append((picture, found.data))
        }
        return try ExportedFiles(name: name, contents: contents)
    }

    var name: String {
        LibraryExport.fileName(for: title)
    }

    private func pictures() async throws -> [String: EditorPicture] {
        guard let item else { return [:] }
        return try await store.pictures(of: item)
    }

    private func missingCover(in pictures: [String: EditorPicture]) -> String? {
        guard let cover, pictures[cover] != nil, !Self.shows(cover, in: body) else { return nil }
        return cover
    }

    private static func shows(_ picture: String, in text: String) -> Bool {
        text.contains(NotePicture.address(of: picture)) || text.contains(picture)
    }

    private func loader(for pictures: [String: EditorPicture]) -> EditorImageLoader {
        let types = Dictionary(pictures.values.map { ($0.file.id, $0.file.type) }, uniquingKeysWith: { first, _ in first })
        return EditorPicture.loader(for: pictures, library: nil) { [store] file, maxSide in
            guard let image = try? await store.thumbnail(of: file, maxSide: maxSide) else { return nil }
            return Self.encode(image, as: types[file]) ?? Self.encode(image, as: UTType.png.identifier)
        }
    }

    private static func encode(_ image: CGImage, as type: String?) -> (data: Data, type: String)? {
        let data = NSMutableData()
        guard let type, let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (data as Data, UTType(type)?.preferredMIMEType ?? "application/octet-stream")
    }
}

struct ExportedFiles {
    let name: String
    let urls: [URL]
    private let folder: URL

    init(name: String, contents: [(name: String, data: Data)]) throws {
        self.name = name
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("river-exports/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var urls: [URL] = []
        for file in contents {
            let url = folder.appendingPathComponent((file.name as NSString).lastPathComponent)
            try file.data.write(to: url)
            urls.append(url)
        }
        self.urls = urls
    }

    init(archive: String) throws {
        name = (archive as NSString).deletingPathExtension
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("river-exports/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        urls = [folder.appendingPathComponent(archive)]
    }

    var single: URL? { urls.count == 1 ? urls[0] : nil }

    func save(to destination: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            try manager.trashItem(at: destination, resultingItemURL: nil)
        }
        try manager.copyItem(at: single ?? folder, to: destination)
    }

    func discard() {
        try? FileManager.default.removeItem(at: folder)
    }
}
