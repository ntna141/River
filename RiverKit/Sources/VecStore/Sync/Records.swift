import CloudKit
import GRDB

enum Records {
    static let type = "Document"

    static func id(namespace: String, document: String) -> CKRecord.ID {
        CKRecord.ID(recordName: document, zoneID: CKRecordZone.ID(zoneName: namespace))
    }

    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 255 && !id.hasPrefix("_") && id.allSatisfy(\.isASCII)
    }

    static func record(id: CKRecord.ID, systemFields: Data?, attributes: [AttributeRow]) -> CKRecord {
        let record = systemFields.flatMap(decode) ?? CKRecord(recordType: type, recordID: id)
        for attribute in attributes {
            record.encryptedValues["v_" + attribute.name] = value(attribute.value)
            record.encryptedValues["t_" + attribute.name] = attribute.modifiedAt
        }
        return record
    }

    static func changes(_ record: CKRecord) -> [AttributeChange] {
        record.encryptedValues.allKeys().compactMap { key in
            guard key.hasPrefix("t_"), let modifiedAt: Int64 = record.encryptedValues[key] else { return nil }
            let name = String(key.dropFirst(2))
            return AttributeChange(name: name, value: databaseValue(record.encryptedValues["v_" + name]), modifiedAt: modifiedAt)
        }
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

    private static func value(_ value: DatabaseValue) -> (any __CKRecordObjCValue)? {
        switch value.storage {
        case .null: nil
        case .int64(let int): NSNumber(value: int)
        case .double(let double): NSNumber(value: double)
        case .string(let string): string as NSString
        case .blob(let data): data as NSData
        }
    }

    private static func databaseValue(_ value: (any __CKRecordObjCValue)?) -> DatabaseValue {
        switch value {
        case let string as String: string.databaseValue
        case let number as NSNumber: CFNumberIsFloatType(number) ? number.doubleValue.databaseValue : number.int64Value.databaseValue
        case let data as Data: data.databaseValue
        default: .null
        }
    }
}
