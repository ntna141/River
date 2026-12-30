import Foundation
import Loro

struct ItemDoc {
    static let compareLimitMilliseconds = 50.0
    static let smallestRewrite = 1000

    let document: LoroDoc
    let id: Item.ID
    private let loaded: VersionVector

    init(_ id: Item.ID, saved: [Data] = [], author: UInt64) throws {
        document = LoroDoc()
        for bytes in saved {
            _ = try document.import(bytes: bytes)
        }
        try document.setPeerId(peer: author)
        loaded = document.oplogVv()
        self.id = id
    }

    private init(_ id: Item.ID, document: LoroDoc) {
        self.document = document
        loaded = document.oplogVv()
        self.id = id
    }

    var version: Data {
        document.oplogFrontiers().encode()
    }

    func snapshot() throws -> Data {
        let older = olderVersions
        if older.count == 2, let cut = try? Frontiers.decode(bytes: older[0]),
           let trimmed = try? document.export(mode: .shallowSnapshot(frontiers: cut)) {
            return trimmed
        }
        return try document.export(mode: .snapshot)
    }

    func changesSinceLoaded() throws -> Data {
        try document.export(mode: .updates(from: loaded))
    }

    @discardableResult
    func merge(_ other: ItemDoc) throws -> Bool {
        do {
            let latest = [edited, other.edited].compactMap(\.self).max()
            let changes = try other.document.export(mode: .updates(from: document.oplogVv()))
            guard try document.import(bytes: changes).pending == nil else { return false }
            if let latest, edited ?? .distantPast < latest {
                try setEdited(latest)
            }
            return true
        } catch LoroError.ImportUpdatesThatDependsOnOutdatedVersion {
            return false
        }
    }

    func fork(at version: Data) -> ItemDoc? {
        let fork = LoroDoc()
        guard let seen = try? Frontiers.decode(bytes: version),
              let state = try? document.export(mode: .stateOnly(frontiers: seen)),
              (try? fork.import(bytes: state)) != nil
        else {
            return nil
        }
        return ItemDoc(id, document: fork)
    }

    func undo(_ edit: UndoableEdits.Edit, from version: Data) throws -> Bool {
        if version == edit.versionAfter {
            try self.edit(edit.before)
            return true
        }
        guard let fork = fork(at: edit.versionAfter) else { return false }
        try fork.edit(edit.before)
        return try merge(fork)
    }

    func history(at version: Data) -> ItemDoc? {
        guard let seen = try? Frontiers.decode(bytes: version), let past = try? document.forkAt(frontiers: seen) else { return nil }
        return ItemDoc(id, document: past)
    }

    func fill(
        text: String, source: Item.Source?, sources: [SourceLink] = [], kind: Item.Kind? = nil, asset: String? = nil,
        cloudAsset: String? = nil, at date: Date
    ) throws {
        let fields = document.getMap(id: "item")
        try fields.insert(key: "created", v: date.milliseconds)
        if !sources.isEmpty {
            let links = sources.map { LoroValue.map(value: ["title": .string(value: $0.title), "link": .string(value: $0.url.absoluteString)]) }
            try fields.insert(key: "sources", v: LoroValue.list(value: links))
        }
        let stored = source?.fields
        let values: [(key: String, value: String?)] = [
            ("link", stored?.link), ("app", stored?.app), ("bundleID", stored?.bundleID), ("window", stored?.window),
            ("asset", asset), ("cloudAsset", cloudAsset),
        ]
        for (key, value) in values {
            if let value {
                try fields.insert(key: key, v: value)
            }
        }
        if let kind {
            try setKind(kind)
        }
        try setText(text)
    }

    func setKind(_ kind: Item.Kind) throws {
        let fields = document.getMap(id: "item")
        if case .string(kind.rawValue)? = fields.get(key: "kind")?.asValue() { return }
        try fields.insert(key: "kind", v: kind.rawValue)
    }

    func setPin(_ pin: Double?) throws {
        let fields = document.getMap(id: "item")
        let stored = fields.get(key: "pin")?.asValue()
        if let pin {
            if case .double(pin)? = stored { return }
            try fields.insert(key: "pin", v: pin)
        } else if stored != nil {
            try fields.delete(key: "pin")
        }
    }

    func setTrashed(_ date: Date?) throws {
        let fields = document.getMap(id: "item")
        if let date {
            guard trashed == nil else { return }
            try fields.insert(key: "trashed", v: date.milliseconds)
        } else if fields.get(key: "trashed") != nil {
            try fields.delete(key: "trashed")
        }
    }

    var trashed: Date? {
        guard case let .i64(date)? = document.getMap(id: "item").get(key: "trashed")?.asValue() else { return nil }
        return Date(milliseconds: date)
    }

    func setAppIcon(_ icon: Data) throws {
        guard icon != appIcon else { return }
        try document.getMap(id: "item").insert(key: "appIcon", v: LoroValue.binary(value: icon))
    }

    var appIcon: Data? {
        guard case let .binary(icon)? = document.getMap(id: "item").get(key: "appIcon")?.asValue() else { return nil }
        return icon
    }

    private func setEdited(_ date: Date) throws {
        try document.getMap(id: "item").insert(key: "edited", v: date.milliseconds)
    }

    var edited: Date? {
        guard case let .i64(date)? = document.getMap(id: "item").get(key: "edited")?.asValue() else { return nil }
        return Date(milliseconds: date)
    }

    func hasUndatedEdit(since seen: VersionVector) -> Bool {
        seen.getMissingSpan(target: document.oplogVv()).contains { span in
            let changed = document.getChangedContainersIn(
                id: Id(peer: span.peer, counter: span.counter.start), len: UInt32(span.counter.end - span.counter.start)
            )
            return changed.contains(.root(name: "note", containerType: .text)) && !changed.contains(.root(name: "item", containerType: .map))
        }
    }

    func edit(_ text: String, at date: Date = Date()) throws {
        let before = version
        try setText(text)
        if version != before {
            try setEdited(max(date, edited ?? date))
        }
    }

    func setText(_ text: String) throws {
        let text = Item.noteText(text)
        let note = document.getText(id: "note")
        let before = (version: version, length: Int(note.lenUnicode()), operations: document.lenOps())
        do {
            try note.update(s: text, options: UpdateOptions(timeoutMs: Self.compareLimitMilliseconds, useRefinedDiff: true))
        } catch is UpdateTimeoutError {
            let old = Array(note.description.unicodeScalars)
            let new = Array(text.unicodeScalars)
            var prefix = 0
            while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] {
                prefix += 1
            }
            var suffix = 0
            while suffix < old.count - prefix, suffix < new.count - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
                suffix += 1
            }
            _ = try note.splice(
                pos: UInt32(prefix), len: UInt32(old.count - prefix - suffix),
                s: String(String.UnicodeScalarView(new[prefix..<new.count - suffix]))
            )
        }
        let removed = (Int(document.lenOps() - before.operations) - (Int(note.lenUnicode()) - before.length)) / 2
        if removed >= Self.smallestRewrite, removed * 3 >= before.length {
            let kept = (olderVersions + [before.version]).suffix(2).map { LoroValue.binary(value: $0) }
            try document.getMap(id: "item").insert(key: "olderVersions", v: LoroValue.list(value: kept))
        }
    }

    var sources: [SourceLink] {
        guard case let .list(values)? = document.getMap(id: "item").get(key: "sources")?.asValue() else { return [] }
        return values.compactMap { value in
            guard case let .map(fields) = value, case let .string(title)? = fields["title"], case let .string(link)? = fields["link"],
                  let url = URL(string: link)
            else {
                return nil
            }
            return SourceLink(title: title, url: url)
        }
    }

    var olderVersions: [Data] {
        guard case let .list(values)? = document.getMap(id: "item").get(key: "olderVersions")?.asValue() else { return [] }
        return values.compactMap { if case let .binary(version) = $0 { version } else { nil } }
    }

    func setFileText(_ text: String, of file: FileID, page: Int) throws {
        let key = "\(file.rawValue)/\(page)"
        let stored = document.getMap(id: "fileText")
        if case .string(text)? = stored.get(key: key)?.asValue() { return }
        try stored.insert(key: key, v: text)
    }

    func removeFileText(of file: FileID) throws {
        let stored = document.getMap(id: "fileText")
        for key in stored.keys() where key.hasPrefix(file.rawValue + "/") {
            try stored.delete(key: key)
        }
    }

    var fileText: [FileID: [Int: String]] {
        let stored = document.getMap(id: "fileText")
        var pages: [FileID: [Int: String]] = [:]
        for key in stored.keys() {
            let parts = key.split(separator: "/")
            guard parts.count == 2, let page = Int(parts[1]), case let .string(text)? = stored.get(key: key)?.asValue() else { continue }
            pages[FileID(rawValue: String(parts[0])), default: [:]][page] = text
        }
        return pages
    }

    var item: Item {
        get throws {
            let fields = document.getMap(id: "item")
            guard case let .i64(created)? = fields.get(key: "created")?.asValue() else {
                log.error("item \(id.rawValue, privacy: .public) has no created date")
                throw LibraryError.corrupt(id)
            }
            func string(_ key: String) -> String? {
                if case let .string(stored)? = fields.get(key: key)?.asValue() { stored } else { nil }
            }
            let pin: Double? = if case let .double(place)? = fields.get(key: "pin")?.asValue(), place > 0 { place } else { nil }
            let createdAt = Date(milliseconds: created)
            return Item(
                id: id, createdAt: createdAt, editedAt: max(createdAt, edited ?? createdAt), text: document.getText(id: "note").description, tags: [],
                source: Item.Source(.init(link: string("link"), app: string("app"), bundleID: string("bundleID"), window: string("window"))),
                origin: Tags.origin(link: string("link"), app: string("app")),
                kind: string("kind").flatMap(Item.Kind.init(rawValue:)), pin: pin, asset: string("asset"),
                cloudAsset: string("cloudAsset"), trashed: trashed
            )
        }
    }
}
