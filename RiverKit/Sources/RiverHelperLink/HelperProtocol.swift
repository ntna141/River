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

public enum HelperTip: String, Codable, Equatable, Sendable {
    case capture
    case select
    case selectAgain
    case open
    case write
    case expand
    case edit
    case readText
    case makeNote
    case made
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

public struct HelperCrop: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct HelperFile: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let type: String
    public let crop: HelperCrop?
    public let path: String?
    public let size: Int64

    public init(id: String, name: String, type: String, crop: HelperCrop?, path: String?, size: Int64) {
        self.id = id
        self.name = name
        self.type = type
        self.crop = crop
        self.path = path
        self.size = size
    }
}

public struct HelperPicture: Codable, Equatable, Sendable {
    public let file: HelperFile
    public let width: Double?
    public let height: Double?

    public init(file: HelperFile, width: Double?, height: Double?) {
        self.file = file
        self.width = width
        self.height = height
    }
}

public struct HelperSource: Codable, Equatable, Sendable {
    public let title: String
    public let url: URL

    public init(title: String, url: URL) {
        self.title = title
        self.url = url
    }
}

public struct HelperItemDetail: Codable, Equatable, Sendable {
    public let entry: HelperEntry
    public let text: String
    public let version: Data?
    public let pictures: [HelperPicture]
    public let isGone: Bool

    public init(
        entry: HelperEntry,
        text: String,
        version: Data?,
        pictures: [HelperPicture],
        isGone: Bool
    ) {
        self.entry = entry
        self.text = text
        self.version = version
        self.pictures = pictures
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
    case saveLink(URL, tags: [String])
}

public struct HelperImport: Codable, Equatable, Sendable {
    public let saved: Int
    public let duplicates: Int
    public let failure: String?

    public init(saved: Int, duplicates: Int, failure: String?) {
        self.saved = saved
        self.duplicates = duplicates
        self.failure = failure
    }
}

public enum HelperNoteRequest: Codable, Equatable, Sendable {
    case load(itemID: String)
    case state(itemID: String)
    case version(itemID: String)
    case create(text: String, tags: [String])
    case save(itemID: String, text: String, version: Data)
    case addPicture(itemID: String, path: String, type: String)
    case copyPicture(itemID: String, fileID: String)
    case pictures(itemID: String)
    case files(itemID: String)
    case capturedText(itemID: String, preferredFileID: String?)
    case sources(itemID: String)
    case makeNote(fileID: String)
    case tags(itemID: String?)
    case addTag(itemID: String, tag: String)
    case removeTag(itemID: String, tag: String)
    case beginEditing(itemID: String)
    case endEditing(itemID: String)
}

public enum HelperNoteReply: Codable, Equatable, Sendable {
    case loaded(HelperItemDetail)
    case text(String, version: Data)
    case saved(String, version: Data, typedVersion: Data)
    case version(Data)
    case created(HelperEntry, text: String, version: Data)
    case addedPicture(name: String)
    case pictures([HelperPicture])
    case files([HelperFile])
    case capturedText(String, fileID: String)
    case noCapturedText
    case sources([HelperSource])
    case madeNote(HelperEntry)
    case tags(available: [String], chosen: [String]?)
    case done
    case gone
    case failed
}

public enum HelperCommand: Codable, Equatable, Sendable {
    case showFrame(HelperRect)
    case finishFrame
    case showPopup(HelperRect, HelperPopupMessage)
    case showTip(HelperTip?)
    case selectRegion(requestID: UUID)
    case cancelRegionSelection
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
    case notchNoteReply(requestID: UUID, HelperNoteReply)
    case notchChanged(requestID: UUID, succeeded: Bool)
    case notchImported(requestID: UUID, HelperImport)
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
    case regionSelected(requestID: UUID, rect: HelperRect?)
    case openSettings
    case quitRiver
    case notchOpened(note: Bool)
    case notchResumed
    case notchSearch(requestID: UUID, query: String, tag: String?, origin: String?, limit: Int)
    case notchThumbnail(requestID: UUID, fileID: String, maxSide: Int)
    case notchNote(requestID: UUID, HelperNoteRequest)
    case notchChange(requestID: UUID, HelperChange)
    case notchImport(requestID: UUID, paths: [String], tags: [String])
    case retryModel
    case tipBack
    case tipNext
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
