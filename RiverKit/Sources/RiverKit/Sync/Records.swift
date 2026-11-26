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
