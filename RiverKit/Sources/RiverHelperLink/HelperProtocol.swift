#if os(macOS)
import CoreGraphics
import Foundation

public struct HelperRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(_ rect: CGRect) {
        x = rect.origin.x
        y = rect.origin.y
        width = rect.size.width
        height = rect.size.height
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

public enum HelperPopupMessage: String, Codable, Equatable, Sendable {
    case caught
    case pageNotRead
    case modelNotReady
}

public enum HelperModelStatus: Codable, Equatable, Sendable {
    case ready
    case preparing
    case downloading(Double)
    case failed
}

public struct HelperEntry: Codable, Equatable, Sendable {
    public let id: String
    public let link: URL?
    public let from: String
    public let day: String
    public let app: String?
    public let appID: String?
    public let pictureFileID: String?
    public let pictureAspect: Double?
    public let kind: String
    public let title: String
    public let excerpt: String
    public let tags: [String]
    public let isSnippet: Bool
    public let topics: [String]
    public let isPinned: Bool

    public init(
        id: String,
        link: URL?,
        from: String,
        day: String,
        app: String?,
        appID: String?,
        pictureFileID: String?,
        pictureAspect: Double?,
        kind: String,
        title: String,
        excerpt: String,
        tags: [String],
        isSnippet: Bool,
        topics: [String],
        isPinned: Bool
    ) {
        self.id = id
        self.link = link
        self.from = from
        self.day = day
        self.app = app
        self.appID = appID
        self.pictureFileID = pictureFileID
        self.pictureAspect = pictureAspect
        self.kind = kind
        self.title = title
        self.excerpt = excerpt
        self.tags = tags
        self.isSnippet = isSnippet
        self.topics = topics
        self.isPinned = isPinned
    }
}

public struct HelperPicture: Codable, Equatable, Sendable {
    public let name: String
    public let fileID: String
    public let type: String
    public let localPath: String?
    public let width: Double?
    public let height: Double?
    public let cropX: Double?
    public let cropY: Double?
    public let cropWidth: Double?
    public let cropHeight: Double?

    public init(
        name: String,
        fileID: String,
        type: String,
        localPath: String?,
        width: Double?,
        height: Double?,
        cropX: Double?,
        cropY: Double?,
        cropWidth: Double?,
        cropHeight: Double?
    ) {
        self.name = name
        self.fileID = fileID
        self.type = type
        self.localPath = localPath
        self.width = width
        self.height = height
        self.cropX = cropX
        self.cropY = cropY
        self.cropWidth = cropWidth
        self.cropHeight = cropHeight
    }
}

public struct HelperItemDetail: Codable, Equatable, Sendable {
    public let entry: HelperEntry
    public let text: String
    public let version: Data?
    public let pictures: [HelperPicture]
    public let capturedText: String
    public let isGone: Bool

    public init(
        entry: HelperEntry,
        text: String,
        version: Data?,
        pictures: [HelperPicture],
        capturedText: String,
        isGone: Bool
    ) {
        self.entry = entry
        self.text = text
        self.version = version
        self.pictures = pictures
        self.capturedText = capturedText
        self.isGone = isGone
    }
}

public enum HelperChange: Codable, Equatable, Sendable {
    case pin(itemID: String, isPinned: Bool)
    case movePin(itemID: String, afterID: String?, beforeID: String?)
    case tag(itemIDs: [String], tag: String)
    case untag(itemIDs: [String], tag: String)
    case delete(itemIDs: [String])
    case restore(itemIDs: [String])
    case copyText(itemID: String)
    case copyImage(fileID: String)
}

public enum HelperCommand: Codable, Equatable, Sendable {
    case showFrame(HelperRect)
    case finishFrame
    case showPopup(HelperRect, HelperPopupMessage)
    case setHotKey(ShortcutAction, HotKey)
    case setShortcutPaused(Bool)
    case setAppearance(String)
    case setModelStatus(HelperModelStatus)
    case setUserTags([String])
    case dismissNotch
    case press(ShortcutAction)
    case notchSearchResults(requestID: UUID, matches: [HelperEntry], isSearchingMeaning: Bool)
    case notchSimilarResults(requestID: UUID, similar: [HelperEntry])
    case notchThumbnailResult(requestID: UUID, fileID: String, maxSide: Int, data: Data?)
    case notchItemDetail(requestID: UUID, detail: HelperItemDetail?)
    case notchNoteSaved(requestID: UUID, itemID: String, text: String?, version: Data?)
    case notchPictureAdded(requestID: UUID, picture: HelperPicture?)
    case notchChanged(requestID: UUID, succeeded: Bool)
    case libraryUpdated
}

public enum HelperEvent: Codable, Equatable, Sendable {
    case press(ShortcutAction)
    case toggleRiver
    case interruptCatch
    case openRiver
    case openItem(String)
    case openSearch(query: String, tag: String?, origin: String?)
    case catchWindow
    case catchRegion
    case openSettings
    case quitRiver
    case notchOpened(note: Bool)
    case notchSearch(requestID: UUID, query: String, tag: String?, origin: String?, limit: Int)
    case notchThumbnail(requestID: UUID, fileID: String, maxSide: Int)
    case notchCreateNote(requestID: UUID, text: String)
    case notchLoadItem(requestID: UUID, itemID: String)
    case notchSaveNote(requestID: UUID, itemID: String, text: String, version: Data)
    case notchAddPicture(requestID: UUID, itemID: String, path: String, type: String)
    case notchChange(requestID: UUID, HelperChange)
    case retryModel
}

public enum HelperFrame {
    public static let maxBytes = 16 << 20

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let payload = try JSONEncoder().encode(value)
        var length = UInt32(payload.count).bigEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(payload)
        return framed
    }

    public static func take(from buffer: inout Data) -> Data? {
        guard buffer.count >= 4 else { return nil }
        let length = Int(
            UInt32(buffer[buffer.startIndex]) << 24
                | UInt32(buffer[buffer.startIndex + 1]) << 16
                | UInt32(buffer[buffer.startIndex + 2]) << 8
                | UInt32(buffer[buffer.startIndex + 3])
        )
        guard length >= 0, length <= maxBytes else {
            buffer.removeAll()
            return nil
        }
        guard buffer.count >= 4 + length else { return nil }
        let start = buffer.startIndex + 4
        let payload = Data(buffer[start..<(start + length)])
        buffer.removeSubrange(buffer.startIndex..<(start + length))
        return payload
    }
}
#endif
