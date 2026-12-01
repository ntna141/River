import CloudKit
import Foundation

struct CloudChanges: Equatable, Sendable {
    var saveRecords: [CKRecord.ID] = []
    var deleteRecords: [CKRecord.ID] = []
    var saveZones: [CKRecordZone.ID] = []
}

enum Records {
    static let type = "Item"
    static let zone = CKRecordZone.ID(zoneName: "River")
    static let inlineLimit = 500_000

    static func id(_ item: Item.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: item.rawValue, zoneID: zone)
    }

    static func item(_ id: CKRecord.ID) -> Item.ID {
        Item.ID(rawValue: id.recordName)
    }

    static let fileType = "File"
    private static let filePrefix = "file-"

    static func id(_ file: FileID) -> CKRecord.ID {
        CKRecord.ID(recordName: filePrefix + file.rawValue, zoneID: zone)
    }

    static func file(_ id: CKRecord.ID) -> FileID? {
        guard id.recordName.hasPrefix(filePrefix) else { return nil }
        return FileID(rawValue: String(id.recordName.dropFirst(filePrefix.count)))
    }

    static let tagType = "Tag"
    static let linkType = "ItemTag"
    static let types = [type, fileType, tagType, linkType]
    private static let tagPrefix = "tag-"
    private static let linkPrefix = "link-"
    private static let tagLength = 36

    static func tagID(_ tag: String) -> CKRecord.ID {
        CKRecord.ID(recordName: tagPrefix + tag, zoneID: zone)
    }

    static func tag(_ id: CKRecord.ID) -> String? {
        id.recordName.hasPrefix(tagPrefix) ? String(id.recordName.dropFirst(tagPrefix.count)) : nil
    }

    static func linkID(item: Item.ID, tag: String) -> CKRecord.ID {
        CKRecord.ID(recordName: linkPrefix + tag + "-" + item.rawValue, zoneID: zone)
    }

    static func link(_ id: CKRecord.ID) -> (item: Item.ID, tag: String)? {
        guard id.recordName.hasPrefix(linkPrefix) else { return nil }
        let rest = id.recordName.dropFirst(linkPrefix.count)
        guard rest.count > tagLength + 1, rest.dropFirst(tagLength).first == "-" else { return nil }
        return (Item.ID(rawValue: String(rest.dropFirst(tagLength + 1))), String(rest.prefix(tagLength)))
    }

    static func named(_ name: String) -> CKRecord.ID {
        CKRecord.ID(recordName: name, zoneID: zone)
    }

    static func record(_ tag: StoredTag, cloud: Data?) -> CKRecord {
        let record = cloud.flatMap(decode) ?? CKRecord(recordType: tagType, recordID: tagID(tag.id))
        record.encryptedValues["name"] = tag.name
        record.encryptedValues["created"] = tag.created
        record.encryptedValues["version"] = tag.version
        return record
    }

    static func remoteTag(_ record: CKRecord) -> StoredTag? {
        guard let id = tag(record.recordID), id.count == tagLength, let name: String = record.encryptedValues["name"],
              let created: Int64 = record.encryptedValues["created"], let version: Int64 = record.encryptedValues["version"]
        else { return nil }
        let normalised = Tags.normalised(name)
        return normalised.isEmpty ? nil : StoredTag(id: id, name: normalised, created: created, version: version)
    }

    static func linkRecord(item: Item.ID, tag: String) -> CKRecord {
        let record = CKRecord(recordType: linkType, recordID: linkID(item: item, tag: tag))
        record["item"] = CKRecord.Reference(recordID: id(item), action: .deleteSelf)
        return record
    }

    struct RemoteFile {
        let id: FileID
        let item: Item.ID
        let name: String
        let type: String
        let crop: Crop?
        let contents: URL?
    }

    static func record(_ file: StoredFile, cloud: Data?, contents: URL) -> CKRecord {
        let existing = cloud.flatMap(decode)
        let record = existing ?? CKRecord(recordType: fileType, recordID: id(file.id))
        record["item"] = CKRecord.Reference(recordID: id(file.item), action: .deleteSelf)
        record.encryptedValues["name"] = file.name
        record.encryptedValues["type"] = file.type
        record.encryptedValues["crop"] = file.crop.map { [$0.x, $0.y, $0.width, $0.height] }
        if existing == nil, file.size != nil {
            record["contents"] = CKAsset(fileURL: contents)
        }
        return record
    }

    static func remoteFile(_ record: CKRecord) -> RemoteFile? {
        guard let id = file(record.recordID), let item = (record["item"] as? CKRecord.Reference)?.recordID,
              let name: String = record.encryptedValues["name"], let type: String = record.encryptedValues["type"]
        else { return nil }
        let crop = (record.encryptedValues["crop"] as [Double]?).flatMap { values in
            values.count == 4 ? Crop(x: values[0], y: values[1], width: values[2], height: values[3]) : nil
        }
        return RemoteFile(
            id: id, item: Self.item(item), name: name, type: type, crop: crop,
            contents: (record["contents"] as? CKAsset)?.fileURL
        )
    }

    static func record(_ item: Item.ID, cloud: Data?, document: Data, version: Data, outbox: URL) throws -> CKRecord {
        let record = cloud.flatMap(decode) ?? CKRecord(recordType: type, recordID: id(item))
        record.encryptedValues["version"] = version
        if document.count <= inlineLimit {
            record.encryptedValues["doc"] = document
            record["file"] = nil
        } else {
            let file = outbox.appendingPathComponent(item.rawValue)
            try document.write(to: file, options: .atomic)
            record.encryptedValues["doc"] = nil
            record["file"] = CKAsset(fileURL: file)
        }
        return record
    }

    static func document(_ record: CKRecord) -> Data? {
        if let inline: Data = record.encryptedValues["doc"] {
            return inline
        }
        return (record["file"] as? CKAsset)?.fileURL.flatMap { try? Data(contentsOf: $0) }
    }

    static func version(_ record: CKRecord) -> Data? {
        record.encryptedValues["version"]
    }

    static func systemFields(_ record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private static func decode(_ data: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }
}
