import CloudKit
import GRDB
import Testing
@testable import VecStore

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct ConvergenceTests {
    static let namespaces = ["notes", "work"]
    static let ids = ["a", "b", "c", "d"]

    @Test(arguments: 0..<200)
    func devicesConverge(seed: UInt64) throws {
        var random = SeededGenerator(state: seed)
        let cloud = FakeCloud()
        let devices = try (0..<3).map { _ in try Device(cloud) }
        var steps: [String] = []

        for _ in 0..<150 {
            let index = Int.random(in: 0..<devices.count, using: &random)
            let device = devices[index]
            let name = Self.namespaces.randomElement(using: &random)!
            let id = Self.ids.randomElement(using: &random)!
            switch Int.random(in: 0..<100, using: &random) {
            case 0..<5:
                let bulk = (0..<30).map { _ in "bulk\(Int.random(in: 0..<100, using: &random))" }
                if Bool.random(using: &random) {
                    steps.append("\(index) bulk upsert \(name) \(bulk.count)")
                    try device.notes(name).upsert(bulk.map { Self.document($0, &random) })
                } else {
                    steps.append("\(index) bulk delete \(name) \(bulk.count)")
                    try device.notes(name).delete(ids: bulk)
                }
            case 5..<25:
                let document = Self.document(id, &random)
                steps.append("\(index) upsert \(name)/\(id) \(document.attributes)")
                try device.notes(name).upsert([document])
            case 25..<45:
                let document = Self.document(id, &random)
                steps.append("\(index) patch \(name)/\(id) \(document.attributes)")
                try device.notes(name).patch([document])
            case 45..<55:
                steps.append("\(index) delete \(name)/\(id)")
                try device.notes(name).delete(ids: [id])
            case 55..<58:
                steps.append("\(index) deleteNamespace \(name)")
                try device.db.deleteNamespace(name)
            case 58..<80:
                steps.append("\(index) fetch")
                try device.fetch()
            case 80..<97:
                steps.append("\(index) send")
                try device.send()
            case 97..<99:
                steps.append("\(index) relaunch")
                try device.relaunch()
            default:
                steps.append("cloud keychain reset")
                cloud.resetEncryptedData()
            }
        }

        try settleFully(devices)

        let states = try devices.map(Self.state)
        #expect(states[0] == states[1] && states[1] == states[2], "seed \(seed)\n\(steps.joined(separator: "\n"))\n\(states.map { "\($0)" }.joined(separator: "\n"))")
        for device in devices {
            #expect(device.isIdle, "seed \(seed) left work queued: \(device.queue.changes)")
        }

        let rankings = try devices.map { device in
            try states[0].keys.sorted().map { name in
                let notes = try device.notes(name)
                let ranking = try nearest(notes, [0.3, 0.5, 0.7], limit: 1000)
                let withVectors = try notes.query(limit: 1000).filter { vector($0) != nil }.map(\.id)
                #expect(Set(ranking) == Set(withVectors) && ranking.count == withVectors.count, "seed \(seed) \(name)")
                return ranking
            }
        }
        #expect(rankings[0] == rankings[1] && rankings[1] == rankings[2], "seed \(seed) rankings differ: \(rankings)")
        for device in devices {
            #expect(try vectorIndexProblems(device.db.store) == [], "seed \(seed)")
        }
    }

    static func document(_ id: String, _ random: inout SeededGenerator) -> Document {
        var attributes: [String: AttributeValue] = [:]
        if Bool.random(using: &random) {
            attributes["title"] = .string(["milk", "eggs", "bread"].randomElement(using: &random)!)
        }
        if Bool.random(using: &random) {
            attributes["tag"] = .string(["home", "work"].randomElement(using: &random)!)
        }
        if Bool.random(using: &random) {
            attributes["count"] = .int(Int64.random(in: 0..<3, using: &random))
        }
        if Bool.random(using: &random) {
            attributes["embedding"] = .vector((0..<3).map { _ in Float.random(in: 0.1...1, using: &random) })
        }
        if attributes.isEmpty {
            attributes["title"] = .string("milk")
        }
        return Document(id: id, attributes)
    }

    static func state(_ device: Device) throws -> [String: [String: [String]]] {
        try device.db.store.writer.read { db in
            var state: [String: [String: [String]]] = [:]
            for namespace in try Namespaces.all(db) {
                var documents: [String: [String]] = [:]
                for externalID in try Documents.externalIDs(db, namespaceID: namespace.id) {
                    let row = try Documents.find(db, namespaceID: namespace.id, externalID: externalID)!
                    documents[externalID] = try Attributes.all(db, documentID: row.id)
                        .map { attribute in
                            let value = if case .blob(let data) = attribute.value.storage {
                                data.map { String(format: "%02x", $0) }.joined()
                            } else {
                                "\(attribute.value)"
                            }
                            return "\(attribute.name)=\(value)@\(attribute.modifiedAt)"
                        }
                        .sorted()
                }
                if !documents.isEmpty {
                    state[namespace.name] = documents
                }
            }
            return state
        }
    }
}

func settleFully(_ devices: [Device]) throws {
    for _ in 0..<20 {
        for device in devices {
            try device.sync()
        }
        if devices.allSatisfy(\.isIdle) {
            for device in devices {
                try device.fetch()
            }
            if devices.allSatisfy(\.isIdle) {
                return
            }
        }
    }
    Issue.record("devices never settled")
}
