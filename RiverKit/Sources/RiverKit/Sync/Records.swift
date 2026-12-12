import CloudKit
import Foundation

struct CloudChanges: Equatable, Sendable {
    var saveRecords: [CKRecord.ID] = []
    var deleteRecords: [CKRecord.ID] = []
    var saveZones: [CKRecordZone.ID] = []
}

enum RecordKind: String, CaseIterable {
    case item = "Item"
    case tag = "Tag"
    case file = "File"
    case link = "ItemTag"
    case vectors = "Vectors"
}

enum CloudKey: Hashable {
    case item(Item.ID)
    case tag(String)
    case file(FileID)
    case link(item: Item.ID, tag: String)
    case vectors(Item.ID)

    private static let filePrefix = "file-"
    private static let tagPrefix = "tag-"
    private static let linkPrefix = "link-"
    private static let vectorsPrefix = "vec-"
    private static let tagLength = 36

    init?(recordName: String) {
        if recordName.hasPrefix(Self.filePrefix) {
            self = .file(FileID(rawValue: String(recordName.dropFirst(Self.filePrefix.count))))
        } else if recordName.hasPrefix(Self.tagPrefix) {
            let id = String(recordName.dropFirst(Self.tagPrefix.count))
            guard id.count == Self.tagLength else { return nil }
            self = .tag(id)
        } else if recordName.hasPrefix(Self.linkPrefix) {
            let rest = recordName.dropFirst(Self.linkPrefix.count)
            guard rest.count > Self.tagLength + 1, rest.dropFirst(Self.tagLength).first == "-" else { return nil }
            self = .link(item: Item.ID(rawValue: String(rest.dropFirst(Self.tagLength + 1))), tag: String(rest.prefix(Self.tagLength)))
        } else if recordName.hasPrefix(Self.vectorsPrefix) {
            self = .vectors(Item.ID(rawValue: String(recordName.dropFirst(Self.vectorsPrefix.count))))
        } else {
            self = .item(Item.ID(rawValue: recordName))
        }
    }

    init?(_ recordID: CKRecord.ID) {
        self.init(recordName: recordID.recordName)
    }

    var kind: RecordKind {
        switch self {
        case .item: .item
        case .tag: .tag
        case .file: .file
        case .link: .link
        case .vectors: .vectors
        }
    }

    var parent: CloudKey? {
        switch self {
        case .item, .tag, .file: nil
        case .link(let item, _): .item(item)
        case .vectors(let item): .item(item)
        }
    }

    var parent2: CloudKey? {
        switch self {
        case .link(_, let tag): .tag(tag)
        default: nil
        }
    }

    var recordName: String {
        switch self {
        case .item(let id): id.rawValue
        case .tag(let id): Self.tagPrefix + id
        case .file(let id): Self.filePrefix + id.rawValue
        case .link(let item, let tag): Self.linkPrefix + tag + "-" + item.rawValue
        case .vectors(let id): Self.vectorsPrefix + id.rawValue
        }
    }

    var recordID: CKRecord.ID {
        Records.named(recordName)
    }
}

enum Records {
    static let types = RecordKind.allCases.map(\.rawValue)
    static let zone = CKRecordZone.ID(zoneName: "River")
    static let inlineLimit = 500_000

    static func named(_ name: String) -> CKRecord.ID {
        CKRecord.ID(recordName: name, zoneID: zone)
    }

    static func revision(of record: CKRecord) -> Int64 {
        record.encryptedValues["rev"] ?? 0
    }

    static func setRevision(_ revision: Int64, on record: CKRecord) {
        record.encryptedValues["rev"] = revision
    }

    static func record(_ tag: StoredTag, cloud: Data?) -> CKRecord {
        let record = cloud.flatMap(decode) ?? CKRecord(recordType: RecordKind.tag.rawValue, recordID: CloudKey.tag(tag.id).recordID)
        record.encryptedValues["name"] = tag.name
        record.encryptedValues["created"] = tag.created
        return record
    }

    static func remoteTag(_ record: CKRecord) -> StoredTag? {
        guard case let .tag(id)? = CloudKey(record.recordID),
              let name: String = record.encryptedValues["name"],
              let created: Int64 = record.encryptedValues["created"]
        else { return nil }
        let normalised = Tags.normalised(name)
        return normalised.isEmpty ? nil : StoredTag(id: id, name: normalised, created: created)
    }

    static func linkRecord(item: Item.ID, tag: String, kind: TagLinkKind, cloud: Data?) -> CKRecord {
        let record = cloud.flatMap(decode) ?? CKRecord(recordType: RecordKind.link.rawValue, recordID: CloudKey.link(item: item, tag: tag).recordID)
        record["item"] = CKRecord.Reference(recordID: CloudKey.item(item).recordID, action: .deleteSelf)
        record.encryptedValues["kind"] = kind.rawValue
        return record
    }

    static func remoteLinkKind(_ record: CKRecord) -> TagLinkKind {
        (record.encryptedValues["kind"] as Int?).flatMap(TagLinkKind.init(rawValue:)) ?? .manual
    }

    struct RemoteFile {
        let id: FileID
        let item: Item.ID
        let name: String
        let type: String
        let crop: Crop?
        let contents: URL?
    }

    struct WaitingFile: Codable {
        let name: String
        let type: String
        let size: Int64
        let cropX: Double?
        let cropY: Double?
        let cropWidth: Double?
        let cropHeight: Double?

        init(_ file: RemoteFile, size: Int64) {
            name = file.name
            type = file.type
            self.size = size
            cropX = file.crop?.x
            cropY = file.crop?.y
            cropWidth = file.crop?.width
            cropHeight = file.crop?.height
        }

        func remote(id: FileID, item: Item.ID) -> RemoteFile {
            let crop: Crop? = if let cropX, let cropY, let cropWidth, let cropHeight {
                Crop(x: cropX, y: cropY, width: cropWidth, height: cropHeight)
            } else {
                nil
            }
            return RemoteFile(id: id, item: item, name: name, type: type, crop: crop, contents: nil)
        }
    }

    static func record(_ file: StoredFile, cloud: Data?, contents: URL) -> CKRecord {
        let existing = cloud.flatMap(decode)
        let record = existing ?? CKRecord(recordType: RecordKind.file.rawValue, recordID: CloudKey.file(file.id).recordID)
        record["item"] = CKRecord.Reference(recordID: CloudKey.item(file.item).recordID, action: .deleteSelf)
        record.encryptedValues["name"] = file.name
        record.encryptedValues["type"] = file.type
        record.encryptedValues["crop"] = file.crop.map { [$0.x, $0.y, $0.width, $0.height] }
        if existing == nil, file.size != nil {
            record["contents"] = CKAsset(fileURL: contents)
        }
        return record
    }

    static func remoteFile(_ record: CKRecord) -> RemoteFile? {
        guard case let .file(id)? = CloudKey(record.recordID),
              let itemRef = (record["item"] as? CKRecord.Reference)?.recordID,
              case let .item(item)? = CloudKey(itemRef),
              let name: String = record.encryptedValues["name"],
              let type: String = record.encryptedValues["type"]
        else { return nil }
        let crop = (record.encryptedValues["crop"] as [Double]?).flatMap { values in
            values.count == 4 ? Crop(x: values[0], y: values[1], width: values[2], height: values[3]) : nil
        }
        return RemoteFile(
            id: id, item: item, name: name, type: type, crop: crop,
            contents: (record["contents"] as? CKAsset)?.fileURL
        )
    }

    struct StoredVectors: Equatable, Codable {
        struct Entry: Equatable, Codable {
            let file: String?
            let page: Int?
            let start: Int
            let end: Int
            let fingerprint: Data
            let vector: Data
        }

        let model: String
        let chunks: [Entry]

        init(model: String, chunks: [Chunk]) {
            self.model = model
            self.chunks = chunks.map {
                Entry(
                    file: $0.filePage?.file.rawValue, page: $0.filePage?.page, start: $0.start, end: $0.end,
                    fingerprint: $0.fingerprint, vector: $0.vector
                )
            }
        }

        var restored: [Chunk] {
            chunks.map { entry in
                let page = entry.file.flatMap { file in entry.page.map { FilePage(file: FileID(rawValue: file), page: $0) } }
                return Chunk(
                    filePage: page, start: entry.start, end: entry.end, fingerprint: entry.fingerprint, vector: entry.vector
                )
            }
        }

        var isValid: Bool {
            guard !model.isEmpty, let width = chunks.first?.vector.count, width > 0, width.isMultiple(of: 2) else {
                return false
            }
            return chunks.allSatisfy { entry in
                entry.start >= 0 && entry.start <= entry.end
                    && entry.vector.count == width
                    && !entry.fingerprint.isEmpty
                    && (entry.file == nil) == (entry.page == nil)
            }
        }
    }

    static func encodeVectors(_ vectors: StoredVectors) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(vectors)
    }

    static func decodeVectors(_ data: Data) -> StoredVectors? {
        guard let decoded = try? PropertyListDecoder().decode(StoredVectors.self, from: data), decoded.isValid else {
            return nil
        }
        return decoded
    }

    static func record(_ item: Item.ID, vectors: StoredVectors, cloud: Data?, outbox: URL) throws -> CKRecord {
        let key = CloudKey.vectors(item)
        let record = cloud.flatMap(decode) ?? CKRecord(recordType: RecordKind.vectors.rawValue, recordID: key.recordID)
        record["item"] = CKRecord.Reference(recordID: CloudKey.item(item).recordID, action: .deleteSelf)
        try writePayload(
            try encodeVectors(vectors), to: record, inlineKey: "vectors",
            assetName: key.recordName, outbox: outbox
        )
        return record
    }

    static func vectorsPayload(_ record: CKRecord) -> Data? {
        readPayload(from: record, inlineKey: "vectors")
    }

    static func record(_ item: Item.ID, cloud: Data?, document: Data, outbox: URL) throws -> CKRecord {
        let record = cloud.flatMap(decode) ?? CKRecord(recordType: RecordKind.item.rawValue, recordID: CloudKey.item(item).recordID)
        try writePayload(document, to: record, inlineKey: "doc", assetName: item.rawValue, outbox: outbox)
        return record
    }

    static func document(_ record: CKRecord) -> Data? {
        readPayload(from: record, inlineKey: "doc")
    }

    static func writePayload(_ data: Data, to record: CKRecord, inlineKey: String, assetName: String, outbox: URL) throws {
        if data.count <= inlineLimit {
            record.encryptedValues[inlineKey] = data
            record["file"] = nil
        } else {
            let file = outbox.appendingPathComponent(assetName)
            try data.write(to: file, options: .atomic)
            record.encryptedValues[inlineKey] = nil
            record["file"] = CKAsset(fileURL: file)
        }
    }

    static func readPayload(from record: CKRecord, inlineKey: String) -> Data? {
        if let inline: Data = record.encryptedValues[inlineKey] {
            return inline
        }
        return (record["file"] as? CKAsset)?.fileURL.flatMap { try? Data(contentsOf: $0) }
    }

    static func systemFields(_ record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    static func changeTag(_ cloud: Data) -> String? {
        decode(cloud)?.recordChangeTag
    }

    private static func decode(_ data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }
}
