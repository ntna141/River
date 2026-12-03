import CoreGraphics
import Foundation
import RiverCore
import RiverHelperKit
import RiverKit

extension LibraryEntry {
    var helperEntry: HelperEntry {
        HelperEntry(
            id: id.rawValue,
            link: link,
            from: from,
            day: day,
            app: app,
            appID: appID,
            pictureFileID: picture?.file.rawValue,
            pictureAspect: picture?.aspect,
            isScreen: kind == .screen,
            title: title,
            excerpt: excerpt,
            tags: tags,
            isSnippet: isSnippet,
            topics: topics,
            isPinned: isPinned
        )
    }

    init(helper: HelperEntry) {
        self.init(
            id: Item.ID(rawValue: helper.id),
            link: helper.link,
            from: helper.from,
            day: helper.day,
            app: helper.app,
            appID: helper.appID,
            picture: helper.pictureFileID.map { LibraryEntry.Picture(file: FileID(rawValue: $0), aspect: helper.pictureAspect) },
            kind: helper.isScreen ? .screen : .text,
            title: helper.title,
            excerpt: helper.excerpt,
            tags: helper.tags,
            isSnippet: helper.isSnippet,
            topics: helper.topics,
            isPinned: helper.isPinned
        )
    }
}

extension EditorPicture {
    var helperPicture: HelperPicture {
        let localPath: String? = if case .local(let url, _) = file.contents { url.path } else { nil }
        return HelperPicture(
            name: file.name,
            fileID: file.id.rawValue,
            type: file.type,
            localPath: localPath,
            width: size.map { Double($0.width) },
            height: size.map { Double($0.height) },
            cropX: file.crop?.x,
            cropY: file.crop?.y,
            cropWidth: file.crop?.width,
            cropHeight: file.crop?.height
        )
    }

    init(helper: HelperPicture, itemID: Item.ID) {
        let crop: Crop? = if let x = helper.cropX, let y = helper.cropY, let w = helper.cropWidth, let h = helper.cropHeight {
            Crop(x: x, y: y, width: w, height: h)
        } else {
            nil
        }
        let contents: FileInfo.Contents = if let localPath = helper.localPath {
            .local(URL(fileURLWithPath: localPath), size: 0)
        } else {
            .previewOnly
        }
        let info = FileInfo(
            id: FileID(rawValue: helper.fileID),
            item: itemID,
            name: helper.name,
            type: helper.type,
            preview: nil,
            crop: crop,
            contents: contents
        )
        let size: CGSize? = if let width = helper.width, let height = helper.height {
            CGSize(width: width, height: height)
        } else {
            nil
        }
        self.init(file: info, size: size)
    }
}
