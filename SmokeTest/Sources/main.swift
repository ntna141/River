import Foundation
import RiverKit

let container = "iCloud.app.syncedvector.smoketest"
let run = String(UUID().uuidString.prefix(6)).lowercased()
let root = FileManager.default.temporaryDirectory.appendingPathComponent("river-smoke-\(run)")

func check(_ passed: Bool, _ what: String) {
    print(passed ? "PASS  \(what)" : "FAIL  \(what)")
    if !passed {
        exit(1)
    }
}

func settle(_ libraries: [Library]) async throws {
    for _ in 0..<3 {
        for library in libraries {
            try await library.syncNow()
        }
    }
}

do {
    let phone = try Library(directory: root.appendingPathComponent("phone"))
    let mac = try Library(directory: root.appendingPathComponent("mac"))
    try await phone.startSync(cloudKitContainer: container)
    try await mac.startSync(cloudKitContainer: container)

    let id = try await phone.add("smoke \(run): receipt from the airport", tags: ["smoke"])
    try await settle([phone, mac])
    check((try? await mac.item(id).text) == "smoke \(run): receipt from the airport", "an item added on one device reaches the other")
    check(try await mac.search("airport").contains { $0.id == id }, "it is searchable there")

    try await phone.setText("from the phone. smoke \(run)", of: id)
    try await mac.setText("smoke \(run). from the mac", of: id)
    try await mac.tag(id, "merged")
    try await settle([phone, mac])
    let merged = try await phone.item(id)
    check(merged == (try await mac.item(id)), "both devices end with the same item")
    check(merged.text.contains("from the phone") && merged.text.contains("from the mac"), "edits made on both sides both survive")
    check(merged.tags == ["smoke", "merged"], "tags from both sides are kept")

    try await mac.delete(id)
    try await settle([mac, phone])
    check((try? await phone.item(id)) == nil, "a delete reaches the other device")

    try? FileManager.default.removeItem(at: root)
    print("ALL PASSED")
} catch {
    print("FAIL  \(error)")
    exit(1)
}
