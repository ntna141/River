import Foundation
import OSLog
import RiverEditor
import RiverLibrary
import UniformTypeIdentifiers

private let log = Logger(subsystem: "River", category: "Editor")

public typealias EditorThumbnailLoader = @Sendable (FileID, Int) async -> (data: Data, type: String)?

public struct EditorPicture: Equatable, Sendable {
    public let file: FileInfo
    public let size: CGSize?

    public init(file: FileInfo, size: CGSize?) {
        self.file = file
        self.size = size
    }

    public var cacheKey: String {
        if let crop = file.crop {
            return "\(file.id.rawValue)-\(crop.x)-\(crop.y)-\(crop.width)-\(crop.height)"
        }
        return file.id.rawValue
    }

    static func file(ofKey key: String) -> FileID {
        FileID(rawValue: String(key.prefix(UUID().uuidString.count)))
    }

    @concurrent
    public static func pictures(of item: Item.ID, in library: Library) async -> [String: EditorPicture] {
        let files = (try? await library.files(of: item)) ?? []
        return Dictionary(
            files.filter { UTType($0.type)?.conforms(to: .image) == true }
                .map { ($0.name, EditorPicture(file: $0, size: $0.imageShape()?.size)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    public var image: EditorImage {
        var revision = Hasher()
        revision.combine(file.id)
        revision.combine(file.item)
        revision.combine(file.name)
        revision.combine(file.type)
        revision.combine(file.preview)
        switch file.contents {
        case .previewOnly:
            revision.combine(0)
        case .local(let url, let size):
            revision.combine(url)
            revision.combine(size)
        }
        return EditorImage(id: cacheKey, size: size, revision: revision.finalize())
    }

    public static func loader(
        for pictures: [String: EditorPicture],
        library: Library?,
        loadThumbnail: EditorThumbnailLoader?
    ) -> EditorImageLoader {
        { name, maxSide in
            guard let file = pictures[name]?.file else { return nil }
            return await load(file, maxSide: maxSide, from: library, loadThumbnail: loadThumbnail)
        }
    }

    @concurrent
    private static func load(
        _ file: FileInfo,
        maxSide: Int,
        from library: Library?,
        loadThumbnail: EditorThumbnailLoader?
    ) async -> (data: Data, type: String)? {
        if file.crop == nil, case .local(let url, _) = file.contents, let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            return (data, UTType(file.type)?.preferredMIMEType ?? "application/octet-stream")
        }
        if let library, let made = try? await library.thumbnailData(of: file.id, maxSide: maxSide) {
            return (made.data, UTType(made.type)?.preferredMIMEType ?? "image/png")
        }
        if let loadThumbnail, let made = await loadThumbnail(file.id, maxSide) {
            return made
        }
        if case .local = file.contents {
            log.error("could not load the picture \(file.id.rawValue, privacy: .public)")
        }
        return file.preview.map { ($0, "image/jpeg") }
    }
}
