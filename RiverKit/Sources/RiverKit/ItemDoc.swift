import Automerge
import Foundation

struct ItemDoc {
    static let seed = Data(base64Encoded: """
        hW9Kg5PjtjoAdAEQP7kAHNHR2FO1FSPIVye/uQEh8wlszk7tDyQbMfpk0TZ1gn5XPjdAiAtNMIndmb4NmwYBAgMCEwIjAkACVgIHFQshAiMCNAFCA1YC\
        gAECfwB/AX8CfwB/AH8HfgRub3RlBHRhZ3MCAAIBAn4EAAIAAgAA
        """)!

    let document: Document
    let id: Item.ID

    init(_ id: Item.ID, saved: Data = seed, author: ActorId) throws {
        document = try Document(saved)
        document.actor = author
        self.id = id
    }

    func fill(text: String, source: Item.Source?, tags: Set<String>, at date: Date) throws {
        try document.put(obj: .ROOT, key: "created", value: .Timestamp(date))
        if let link = source?.link {
            try document.put(obj: .ROOT, key: "link", value: .String(link))
        }
        try setText(text)
        for tag in tags {
            try setTag(tag, true)
        }
    }

    func setText(_ text: String) throws {
        try document.updateText(obj: object("note"), value: text)
    }

    func setTag(_ tag: String, _ present: Bool) throws {
        let name = Tags.normalised(tag)
        guard !name.isEmpty else { return }
        let tags = try object("tags")
        if present {
            try document.put(obj: tags, key: name, value: .Boolean(true))
        } else {
            for key in document.keys(obj: tags) where Tags.normalised(key) == name {
                try document.delete(obj: tags, key: key)
            }
        }
    }

    var item: Item {
        get throws {
            guard case let .Scalar(.Timestamp(created)) = try document.get(obj: .ROOT, key: "created") else {
                throw corrupt("created")
            }
            var link: String?
            if case let .Scalar(.String(stored)) = try document.get(obj: .ROOT, key: "link") {
                link = stored
            }
            let tags = Set(document.keys(obj: try object("tags")).map(Tags.normalised)).subtracting([""])
            return Item(
                id: id, createdAt: created, text: try document.text(obj: object("note")), tags: tags,
                source: Item.Source(link: link)
            )
        }
    }

    private func object(_ key: String) throws -> ObjId {
        guard case let .Object(object, _) = try document.get(obj: .ROOT, key: key) else {
            throw corrupt(key)
        }
        return object
    }

    private func corrupt(_ missing: String) -> LibraryError {
        log.error("item \(id.rawValue, privacy: .public) has no \(missing, privacy: .public)")
        return .corrupt(id)
    }
}
