import CloudKit
import Foundation
import os
@testable import VecStore

let containerID = "iCloud.app.syncedvector.smoketest"
let run = String(UUID().uuidString.prefix(6)).lowercased()
let started = Date()

func name(_ code: CKError.Code) -> String {
    switch code {
    case .serverRecordChanged: "serverRecordChanged"
    case .zoneNotFound: "zoneNotFound"
    case .unknownItem: "unknownItem"
    case .limitExceeded: "limitExceeded"
    case .invalidArguments: "invalidArguments"
    case .serverRejectedRequest: "serverRejectedRequest"
    default: "code \(code.rawValue)"
    }
}

final class Log: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (lines: [String](), savedKeys: [String: Int]()))
    let device: String

    init(device: String) {
        self.device = device
    }

    var lines: [String] { state.withLock { $0.lines } }
    var savedKeys: [String: Int] { state.withLock { $0.savedKeys } }

    func event(_ event: CKSyncEngine.Event) {
        let line: String? = switch event {
        case .accountChange(let change):
            "account \(change.changeType)"
        case .fetchedDatabaseChanges(let fetched):
            "fetched zones: changed \(fetched.modifications.map(\.zoneID.zoneName)) deleted \(fetched.deletions.map { "\($0.zoneID.zoneName) (\($0.reason))" })"
        case .fetchedRecordZoneChanges(let fetched):
            "fetched records: \(fetched.modifications.count) changed, \(fetched.deletions.count) deleted"
        case .sentDatabaseChanges(let sent):
            "sent zones: saved \(sent.savedZones.map(\.zoneID.zoneName)) deleted \(sent.deletedZoneIDs.map(\.zoneName)) failed saves \(sent.failedZoneSaves.map { "\($0.zone.zoneID.zoneName): \(name($0.error.code))" }) failed deletes \(sent.failedZoneDeletes.map { "\($0.key.zoneName): \(name($0.value.code))" })"
        case .sentRecordZoneChanges(let sent):
            "sent records: \(sent.savedRecords.count) saved, failed \(sent.failedRecordSaves.map { "\($0.record.recordID.recordName): \(name($0.error.code))" })"
        default:
            nil
        }
        if case .sentRecordZoneChanges(let sent) = event {
            state.withLock { state in
                for record in sent.savedRecords {
                    state.savedKeys[record.recordID.recordName] = record.encryptedValues.allKeys().count
                }
            }
        }
        guard let line else { return }
        state.withLock { $0.lines.append(line) }
        print(String(format: "%6.1fs  %@  %@", Date().timeIntervalSince(started), device, line))
    }
}

final class Device {
    let name: String
    let db: SearchDB
    let sync: Sync
    let log: Log

    init(_ name: String, directory: URL) throws {
        self.name = name
        let log = Log(device: name)
        self.log = log
        let store = try Store(path: directory.appendingPathComponent("\(name).sqlite").path)
        sync = try Sync(store: store, containerID: containerID, automaticallySync: false, observe: { log.event($0) })
        db = SearchDB(store: store, sync: sync)
    }

    func send() async throws {
        try await sync.engine.sendChanges()
    }

    func fetch() async throws {
        try await sync.engine.fetchChanges()
    }
}

nonisolated(unsafe) var failures: [String] = []
nonisolated(unsafe) var notes: [String] = []

func check(_ name: String, _ condition: Bool, _ detail: @autoclosure () throws -> String = "") {
    let line = condition ? "PASS  \(name)" : "FAIL  \(name)  \((try? detail()) ?? "")"
    if !condition {
        failures.append(line)
    }
    print(line)
}

func note(_ line: String) {
    notes.append(line)
    print("NOTE  \(line)")
}

func step(_ name: String) {
    print(String(format: "\n%6.1fs  == %@", Date().timeIntervalSince(started), name))
}

func settle(_ devices: [Device]) async throws {
    for _ in 0..<3 {
        for device in devices {
            try await device.fetch()
            try await device.send()
        }
    }
}

func vector(_ seed: Int) -> [Float] {
    var state = UInt64(seed + 1) &* 0x9E37_79B9_7F4A_7C15
    return (0..<768).map { _ in
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(Int64(bitPattern: state >> 11) % 2000) / 1000 - 1
    }
}

let schema: Schema = [
    "title": .init(type: .string, fullText: true),
    "tag": .init(type: .string),
    "embedding": .init(type: .vector(768)),
]

func ids(_ device: Device, _ namespace: String) throws -> [String] {
    try device.db.namespace(namespace, schema: schema).query(limit: 10_000).map(\.id).sorted()
}

Task {
    try? await Task.sleep(for: .seconds(600))
    print("TIMEOUT after 600s")
    exit(2)
}

do {
    let container = CKContainer(identifier: containerID)
    let status = try await container.accountStatus()
    print("account status: \(status.rawValue) (1 = available)")
    guard status == .available else {
        print("FAIL  iCloud account is not available on this Mac")
        exit(1)
    }

    step("removing zones left by earlier runs")
    let stale = try await container.privateCloudDatabase.allRecordZones().map(\.zoneID).filter { $0.zoneName.hasPrefix("smoke") }
    if !stale.isEmpty {
        _ = try await container.privateCloudDatabase.modifyRecordZones(saving: [], deleting: stale)
    }
    print("removed \(stale.map(\.zoneName))")

    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SmokeTest-\(run)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let mac = try Device("A", directory: directory)
    let phone = try Device("B", directory: directory)
    let notes1 = "smoke-\(run)"
    let spaced = "smoke \(run) spaced"

    step("1. records with 768-dim vectors reach the other device")
    try mac.db.namespace(notes1, schema: schema).upsert([
        Document(id: "a", ["title": .string("alpha groceries"), "tag": .string("home"), "embedding": .vector(vector(1))]),
        Document(id: "b", ["title": .string("beta trip"), "tag": .string("work"), "embedding": .vector(vector(2))]),
        Document(id: "c", ["title": .string("gamma notes"), "embedding": .vector(vector(3))]),
    ])
    try await mac.send()
    try await phone.fetch()
    let a = try mac.db.namespace(notes1, schema: schema).get(id: "a")
    check("document arrives intact", try phone.db.namespace(notes1, schema: schema).get(id: "a") == a)
    check("vector search on B", try phone.db.namespace(notes1, schema: schema).query(nearest: ("embedding", vector(2)), limit: 1).map(\.id) == ["b"])
    check("text search on B", try phone.db.namespace(notes1, schema: schema).query(text: "gamma").map(\.id) == ["c"])
    check("filter on B", try phone.db.namespace(notes1, schema: schema).query(filter: .equal("tag", .string("home"))).map(\.id) == ["a"])
    note("saved records come back with \(mac.log.savedKeys["a"] ?? -1) encrypted keys (we send 8 for doc a: v_/t_ for title, tag, embedding, _deleted)")

    step("2. offline edits to different fields on both devices")
    try mac.db.namespace(notes1, schema: schema).patch([Document(id: "a", ["title": .string("alpha edited on A")])])
    try await Task.sleep(for: .milliseconds(5))
    try phone.db.namespace(notes1, schema: schema).patch([Document(id: "a", ["tag": .string("edited-on-B")])])
    try await mac.send()
    try await phone.send()
    try await settle([mac, phone])
    let mergedA = try mac.db.namespace(notes1, schema: schema).get(id: "a")
    let mergedB = try phone.db.namespace(notes1, schema: schema).get(id: "a")
    check("both edits survive", mergedA?.attributes["title"] == .string("alpha edited on A") && mergedA?.attributes["tag"] == .string("edited-on-B"), "\(String(describing: mergedA?.attributes["title"])) \(String(describing: mergedA?.attributes["tag"]))")
    check("devices agree", mergedA == mergedB)
    check("a conflict was reported and handled", phone.log.lines.contains { $0.contains("serverRecordChanged") }, "no serverRecordChanged seen")

    step("3. offline edits to the same field keep the later")
    try mac.db.namespace(notes1, schema: schema).patch([Document(id: "b", ["title": .string("earlier on A")])])
    try await Task.sleep(for: .milliseconds(5))
    try phone.db.namespace(notes1, schema: schema).patch([Document(id: "b", ["title": .string("later on B")])])
    try await phone.send()
    try await mac.send()
    try await settle([mac, phone])
    check("later edit wins on A", try mac.db.namespace(notes1, schema: schema).get(id: "b")?.attributes["title"] == .string("later on B"))
    check("later edit wins on B", try phone.db.namespace(notes1, schema: schema).get(id: "b")?.attributes["title"] == .string("later on B"))

    step("4. delete a document")
    try mac.db.namespace(notes1, schema: schema).delete(ids: ["c"])
    try await settle([mac, phone])
    check("deleted on B", try phone.db.namespace(notes1, schema: schema).get(id: "c") == nil)
    check("gone from B's vector search", try !phone.db.namespace(notes1, schema: schema).query(nearest: ("embedding", vector(3)), limit: 10).map(\.id).contains("c"))

    step("5. a namespace name with spaces")
    try mac.db.namespace(spaced, schema: schema).upsert([Document(id: "s", ["title": .string("spaced")])])
    try await mac.send()
    try await phone.fetch()
    check("zone name with spaces syncs", try phone.db.namespaces().contains(spaced), "B has \(try phone.db.namespaces())")

    step("6. 400 documents in one go")
    try mac.db.namespace(notes1, schema: schema).upsert((0..<400).map { Document(id: "bulk\($0)", ["title": .string("bulk \($0)"), "embedding": .vector(vector(100 + $0))]) })
    let sendStart = Date()
    try await mac.send()
    let sendTime = Date().timeIntervalSince(sendStart)
    let fetchStart = Date()
    try await phone.fetch()
    let fetchTime = Date().timeIntervalSince(fetchStart)
    check("all 400 arrive", try ids(phone, notes1).filter { $0.hasPrefix("bulk") }.count == 400, "B has \(try ids(phone, notes1).filter { $0.hasPrefix("bulk") }.count)")
    note(String(format: "400 records: send %.1fs, fetch %.1fs", sendTime, fetchTime))
    check("vector search over 402 on B", try phone.db.namespace(notes1, schema: schema).query(nearest: ("embedding", vector(150)), limit: 1).map(\.id) == ["bulk50"])

    step("7. delete a namespace, and whether our own zone delete comes back to us")
    let mark = mac.log.lines.count
    try mac.db.deleteNamespace(spaced)
    try await mac.send()
    try await mac.fetch()
    let echoed = mac.log.lines[mark...].contains { $0.hasPrefix("fetched zones") && $0.contains(spaced) }
    note("own zone delete \(echoed ? "IS" : "is NOT") delivered back to the deleting device")
    try await phone.fetch()
    check("namespace deleted on B", try !phone.db.namespaces().contains(spaced))

    step("8. delete a namespace and recreate it before sending")
    let mark8 = mac.log.lines.count
    try mac.db.deleteNamespace(notes1)
    try mac.db.namespace(notes1, schema: schema).upsert([Document(id: "fresh", ["title": .string("fresh start"), "embedding": .vector(vector(9))])])
    try await settle([mac, phone])
    note("A's send order: \(mac.log.lines[mark8...].filter { $0.hasPrefix("sent") })")
    check("A has only the fresh document", try ids(mac, notes1) == ["fresh"], "\(try ids(mac, notes1).prefix(5))")
    check("B has only the fresh document", try ids(phone, notes1) == ["fresh"], "\(try ids(phone, notes1).prefix(5))")
    let zones = try await container.privateCloudDatabase.allRecordZones().map(\.zoneID.zoneName)
    check("the cloud zone exists again", zones.contains(notes1), "\(zones)")

    step("9. clean up")
    try mac.db.deleteNamespace(notes1)
    try await settle([mac, phone])
    check("B has no test namespaces", try phone.db.namespaces().filter { $0.hasPrefix("smoke") }.isEmpty, "\(try phone.db.namespaces())")
    let left = try await container.privateCloudDatabase.allRecordZones().map(\.zoneID.zoneName).filter { $0.hasPrefix("smoke") }
    check("no test zones left in iCloud", left.isEmpty, "\(left)")
    try? FileManager.default.removeItem(at: directory)
} catch {
    failures.append("error: \(error)")
    print("FAIL  stopped by error: \(error)")
}

print("\n== summary (\(String(format: "%.0f", Date().timeIntervalSince(started)))s)")
for line in notes {
    print("NOTE  \(line)")
}
for line in failures {
    print(line)
}
print(failures.isEmpty ? "ALL PASSED" : "\(failures.count) FAILED")
exit(failures.isEmpty ? 0 : 1)
