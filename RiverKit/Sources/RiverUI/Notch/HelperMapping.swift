#if os(macOS)
import CoreGraphics
import Foundation
import RiverHelperLink
import RiverLibrary

extension LibraryEntry {
    public var helperEntry: HelperEntry {
        HelperEntry(
            id: id.rawValue,
            link: link,
            from: from,
            day: day,
            app: app,
            appID: appID,
            pictureFileID: picture?.file.rawValue,
            pictureAspect: picture?.aspect,
            kind: kind.rawValue,
            title: title,
            excerpt: excerpt,
            tags: tags,
            isSnippet: isSnippet,
            topics: topics,
            isPinned: isPinned
        )
    }

    public init(helper: HelperEntry) {
        self.init(
            id: Item.ID(rawValue: helper.id),
            link: helper.link,
            from: helper.from,
            day: helper.day,
            app: helper.app,
            appID: helper.appID,
            picture: helper.pictureFileID.map { LibraryEntry.Picture(file: FileID(rawValue: $0), aspect: helper.pictureAspect) },
            kind: Kind(rawValue: helper.kind) ?? .text,
            title: helper.title,
            excerpt: helper.excerpt,
            tags: helper.tags,
            isSnippet: helper.isSnippet,
            topics: helper.topics,
            isPinned: helper.isPinned
        )
    }
}

extension FileInfo {
    var helperFile: HelperFile {
        let local: (path: String, size: Int64)? = if case .local(let url, let size) = contents { (url.path, size) } else { nil }
        return HelperFile(
            id: id.rawValue,
            name: name,
            type: type,
            crop: crop.map { HelperCrop(x: $0.x, y: $0.y, width: $0.width, height: $0.height) },
            path: local?.path,
            size: local?.size ?? 0
        )
    }

    init(helper: HelperFile, item: Item.ID) {
        self.init(
            id: FileID(rawValue: helper.id),
            item: item,
            name: helper.name,
            type: helper.type,
            crop: helper.crop.flatMap { Crop(x: $0.x, y: $0.y, width: $0.width, height: $0.height) },
            contents: helper.path.map { .local(URL(fileURLWithPath: $0), size: helper.size) } ?? .previewOnly
        )
    }
}

extension EditorPicture {
    var helperPicture: HelperPicture {
        HelperPicture(file: file.helperFile, width: size.map { Double($0.width) }, height: size.map { Double($0.height) })
    }

    init(helper: HelperPicture, itemID: Item.ID) {
        let size: CGSize? = if let width = helper.width, let height = helper.height {
            CGSize(width: width, height: height)
        } else {
            nil
        }
        self.init(file: FileInfo(helper: helper.file, item: itemID), size: size)
    }
}
#endif
