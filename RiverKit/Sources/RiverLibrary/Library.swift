import CloudKit
public import CoreGraphics
public import Foundation
import GRDB
import os
import UniformTypeIdentifiers

let log = Logger(subsystem: "River", category: "Library")

public actor Library {
    enum Access {
        case application
        case appExtension
    }

    let author = UInt64.random(in: 0 ..< .max)
    let outbox: URL
    let pullToken: URL
    private let database: DatabasePool
    private var dataVersion: Int64
    package nonisolated let downloadsDirectory: URL
    private let filesDirectory: URL
    private let thumbnailsDirectory: URL
    private let thumbnailWriter = ThumbnailWriter()
    private var listeners: [AsyncStream<Void>.Continuation] = []
    var embeddingModel: String? { indexer?.embedder.model }
    var embedsPictures: Bool { indexer?.embedder.embedPictures != nil }

    private var indexer: Indexer?
    private var reader: FileReader?
    private var queryEmbeddings: [(model: String, query: String, vector: [Float])] = []
    private var tagProfiles: [String: AutoTagger.TagProfile] = [:]
    private let tagProfileCache: TagProfileCache?
    private var editors: [Item.ID: Int] = [:]
    private var sync: Sync?
    private var syncObserver: (@Sendable (CloudChanges) -> Void)?

    public init(directory: URL) throws {
        try self.init(directory: directory, access: .application)
    }

    init(directory: URL, access: Access) throws {
        tagProfileCache = access == .application ? TagProfileCache(directory: directory) : nil
        downloadsDirectory = directory.appendingPathComponent("downloads")
        filesDirectory = directory.appendingPathComponent("files")
        thumbnailsDirectory = directory.appendingPathComponent("thumbnails")
        outbox = directory.appendingPathComponent("outbox")
        pullToken = directory.appendingPathComponent("pull-token")
        if access == .application {
            try FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
        }
        database = try Schema.open(path: directory.appendingPathComponent("store.sqlite").path, access: access)
        dataVersion = try Self.version(database)
        guard access == .application else { return }
        try? FileManager.default.removeItem(at: outbox)
        try FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true)
        try database.write { [filesDirectory, downloadsDirectory] db in
            try ImportJob.removeOrphans(db, in: downloadsDirectory)
            let stored = Set(try Files.stored(db).map(\.rawValue))
            let strays = try FileManager.default.contentsOfDirectory(atPath: filesDirectory.path).filter { !stored.contains($0) }
            for name in strays {
                remove(filesDirectory.appendingPathComponent(name))
            }
            if !strays.isEmpty {
                log.notice("removed \(strays.count) files with no record")
            }
        }
    }

    deinit {
        for listener in listeners {
            listener.finish()
        }
    }

    @discardableResult
    public func add(
        _ text: String = "", source: Item.Source? = nil, tags: Set<String> = [], kind: Item.Kind? = nil, at date: Date = Date()
    ) throws -> Item.ID {
        let doc = try ItemDoc(Item.ID(), author: author)
        try doc.fill(text: text, source: source, kind: kind, at: date)
        try write { db in
            try Docs.save(db, doc, over: nil)
            try CloudStore.markDirty(db, .item(doc.id))
            try tag(db, doc.id, tags, at: date)
        }
        return doc.id
    }

    @discardableResult
    public func add(
        _ text: String = "", source: Item.Source? = nil, tags: Set<String> = [], kind: Item.Kind? = nil, at date: Date = Date(),
        attaching attachment: Attachment
    ) throws -> (item: Item.ID, file: FileID) {
        let added = try add(text, source: source, tags: tags, kind: kind, at: date, attaching: [attachment])
        return (added.item, added.files[0])
    }

    @discardableResult
    public func add(
        _ text: String = "", source: Item.Source? = nil, tags: Set<String> = [], kind: Item.Kind? = nil, at date: Date = Date(),
        attaching attachments: [Attachment]
    ) throws -> (item: Item.ID, files: [FileID]) {
        try add(note: text, source: source, tags: tags, kind: kind, at: date, attaching: attachments) { _, _, _ in }
    }

    @discardableResult
    public func add(
        _ text: EmbeddedText, kind: Item.Kind, title: String = "", notes: String = "",
        source: Item.Source? = nil, sources: [SourceLink] = [], tags: Set<String> = [],
        asset: String? = nil, cloudAsset: String? = nil, at date: Date = Date(),
        attaching attachment: Attachment, additionalAttachments: [Attachment] = []
    ) throws -> (item: Item.ID, file: FileID) {
        try add(
            text, kind: kind, title: title, notes: notes, source: source, sources: sources, tags: tags,
            asset: asset, cloudAsset: cloudAsset, at: date, attaching: attachment,
            additionalAttachments: additionalAttachments, completing: nil
        )
    }

    package func add(
        _ text: EmbeddedText, kind: Item.Kind, title: String, notes: String,
        source: Item.Source?, sources: [SourceLink] = [], tags: Set<String> = [],
        asset: String? = nil, cloudAsset: String? = nil, at date: Date,
        attaching attachment: Attachment, additionalAttachments: [Attachment], completing download: ImportJob?, skipDuplicate: Bool = false
    ) throws -> (item: Item.ID, file: FileID) {
        let isText = !kind.isCapture
        let file = isText ? attachment : Attachment(
            name: attachment.name, type: attachment.type, contents: attachment.contents, preview: attachment.preview,
            crop: attachment.crop, text: text.text
        )
        let note = isText ? text.text : Titled(title: title, body: notes).text
        let added = try add(
            note: note, source: source, sources: sources, tags: tags, kind: kind, asset: asset, cloudAsset: cloudAsset,
            at: date, attaching: [file] + additionalAttachments, skipDuplicate: skipDuplicate
        ) { db, item, _ in
            if let download { try download.finish(db) }
            if isText, !text.chunks.isEmpty {
                let chunks = text.chunks
                _ = try Vectors.set(db, item: item, model: text.model, chunks: chunks)
                if let parts = try Items.parts(db, item, pictures: false), Vectors.covers(chunks, parts: parts) {
                    try CloudStore.markDirty(db, .vectors(item))
                }
            }
        }
        return (added.item, added.files[0])
    }

    package func addFile(
        note: String, source: Item.Source?, tags: Set<String>, asset: String, at date: Date, attaching attachments: [Attachment],
        completing job: ImportJob?, skipDuplicate: Bool
    ) throws -> Item.ID {
        try add(
            note: note, source: source, tags: tags, kind: .file, asset: asset, at: date, attaching: attachments, skipDuplicate: skipDuplicate
        ) { db, _, _ in
            try job?.finish(db)
        }.item
    }

    @discardableResult
    public func note(from file: FileID) throws -> Item.ID {
        typealias Found = (item: Item, file: FileInfo, files: [FileInfo], text: String)
        let found = try database.read { db -> Found? in
            guard let stored = try Files.file(db, file), let item = try Items.get(db, stored.item) else { return nil }
            let files = try Files.of(db, item: stored.item, location: self.location)
            guard let info = files.first(where: { $0.id == file }) else { return nil }
            let text = try Files.readableText(db, of: file)
            return (item, info, [info] + files.filter { $0.id != file }, text)
        }
        guard let found else { throw LibraryError.unknownFile(file) }
        let note: String
        if found.item.kind == .link || found.item.kind == .file {
            let title = Titled(found.item.text).title
            note = Titled(title: title, body: found.item.kind == .file ? found.text : Titled(found.text).body).text
        } else {
            let picture = NotePicture.line(of: found.file.name)
            let isWritten = found.text.hasPrefix(picture) || Titled(found.text).body.drop(while: \.isNewline).hasPrefix(picture)
            note = isWritten
                ? found.text
                : Titled(title: Titled(found.item.text).title, body: [picture, found.text].filter { !$0.isEmpty }.joined(separator: "\n\n")).text
        }
        let attachments = found.files.map { info in
            let contents: URL? = if case .local(let url, _) = info.contents { url } else { nil }
            return Attachment(name: info.name, type: info.type, contents: contents, preview: info.preview)
        }
        return try add(
            note: note, source: found.item.source, tags: found.item.tags, kind: .note, at: Date(), attaching: attachments
        ) { _, _, _ in }.item
    }

    private func add(
        note: String, source: Item.Source?, sources: [SourceLink] = [], tags: Set<String>, kind: Item.Kind?,
        asset: String? = nil, cloudAsset: String? = nil, at date: Date, attaching attachments: [Attachment],
        skipDuplicate: Bool = false, then finish: (Database, Item.ID, [FileID]) throws -> Void
    ) throws -> (item: Item.ID, files: [FileID]) {
        let doc = try ItemDoc(Item.ID(), author: author)
        try doc.fill(text: note, source: source, sources: sources, kind: kind, asset: asset, cloudAsset: cloudAsset, at: date)
        let files = attachments.map { _ in FileID() }
        for (file, attachment) in zip(files, attachments) where !attachment.text.isEmpty {
            try doc.setFileText(attachment.text, of: file, page: 0)
        }
        do {
            try write { db in
                if skipDuplicate, let asset, try Items.containsAsset(db, asset) { throw DuplicateImport() }
                try Docs.save(db, doc, over: nil)
                try CloudStore.markDirty(db, .item(doc.id))
                try tag(db, doc.id, tags, at: date)
                for (file, attachment) in zip(files, attachments) {
                    let size = try attachment.contents.map { try copy($0, to: location(file)) }
                    try Files.insert(
                        db, file, item: doc.id, name: attachment.name, type: attachment.type, size: size,
                        preview: attachment.preview, crop: attachment.crop
                    )
                    try CloudStore.markDirty(db, .file(file), parent: .item(doc.id))
                }
                try Docs.copyFileText(db, from: doc)
                try finish(db, doc.id, files)
            }
        } catch {
            for file in files {
                remove(location(file))
            }
            throw error
        }
        return (doc.id, files)
    }

    public func setText(_ text: String, of id: Item.ID) throws {
        try change(id) { try $0.edit(text) }
    }

    public func tag(_ id: Item.ID, _ tag: String, at date: Date = Date()) throws {
        try write { db in
            guard try Items.exists(db, id) else {
                throw LibraryError.unknownItem(id)
            }
            try self.tag(db, id, [tag], at: date)
        }
    }

    public func tag(_ ids: [Item.ID], _ tag: String, at date: Date = Date()) throws {
        let name = Tags.normalised(tag)
        guard !ids.isEmpty, !name.isEmpty else { return }
        var seen = Set<Item.ID>()
        let unique = ids.filter { seen.insert($0).inserted }
        try write { db in
            let existing = try unique.filter { try Items.exists(db, $0) }
            guard !existing.isEmpty else { return }
            let made = try Tags.create(db, name, at: date)
            if made.created {
                try CloudStore.markDirty(db, .tag(made.id))
            }
            for id in existing where try Tags.link(db, id, made.id) {
                try CloudStore.markDirty(db, .link(item: id, tag: made.id))
            }
        }
    }

    private func tag(_ db: Database, _ id: Item.ID, _ tags: Set<String>, at date: Date) throws {
        for name in Set(tags.map(Tags.normalised)).sorted() where !name.isEmpty {
            let made = try Tags.create(db, name, at: date)
            if made.created {
                try CloudStore.markDirty(db, .tag(made.id))
            }
            if try Tags.link(db, id, made.id) {
                try CloudStore.markDirty(db, .link(item: id, tag: made.id))
            }
        }
    }

    public func untag(_ id: Item.ID, _ tag: String) throws {
        try write { db in
            guard try Items.exists(db, id) else {
                throw LibraryError.unknownItem(id)
            }
            if let tag = try Tags.id(db, named: Tags.normalised(tag)) {
                switch try Tags.untag(db, id, tag) {
                case .deleted:
                    try CloudStore.markDeleted(db, .link(item: id, tag: tag))
                case .rejected:
                    try CloudStore.markDirty(db, .link(item: id, tag: tag))
                case .unchanged:
                    break
                }
            }
        }
    }

    public func untag(_ ids: [Item.ID], _ tag: String) throws {
        let name = Tags.normalised(tag)
        guard !ids.isEmpty, !name.isEmpty else { return }
        var seen = Set<Item.ID>()
        let unique = ids.filter { seen.insert($0).inserted }
        try write { db in
            guard let tag = try Tags.id(db, named: name) else { return }
            for id in unique where try Items.exists(db, id) {
                switch try Tags.untag(db, id, tag) {
                case .deleted:
                    try CloudStore.markDeleted(db, .link(item: id, tag: tag))
                case .rejected:
                    try CloudStore.markDirty(db, .link(item: id, tag: tag))
                case .unchanged:
                    break
                }
            }
        }
    }

    public func createTag(_ tag: String, at date: Date = Date()) throws {
        let name = Tags.normalised(tag)
        guard !name.isEmpty else { return }
        try write { db in
            let made = try Tags.create(db, name, at: date)
            if made.created {
                try CloudStore.markDirty(db, .tag(made.id))
            }
        }
    }

    public func deleteTag(_ tag: String) throws {
        let removed: String? = try write { db in
            guard let id = try Tags.id(db, named: Tags.normalised(tag)) else { return nil }
            try CloudStore.markDeleted(db, .tag(id))
            _ = try Tags.delete(db, id)
            return id
        }
        if let removed {
            tagProfiles.removeValue(forKey: removed)
        }
    }

    static let tagSpacing: Int64 = 1024

    public func moveTag(_ tag: String, after previous: String? = nil, before next: String? = nil) throws {
        let name = Tags.normalised(tag)
        guard !name.isEmpty else { return }
        let previous = previous.map(Tags.normalised).flatMap { $0.isEmpty ? nil : $0 }
        let next = next.map(Tags.normalised).flatMap { $0.isEmpty ? nil : $0 }
        try write { db in
            let all = try Tags.all(db)
            guard let current = all.first(where: { $0.name == name }) else { return }
            let others = all.filter { $0.id != current.id }
            let place = others.firstIndex { $0.name == next }
                ?? others.firstIndex { $0.name == previous }.map { $0 + 1 }
                ?? others.count
            let high = place > 0 ? others[place - 1].created : nil
            let low = place < others.count ? others[place].created : nil
            if current.created < high ?? .max, current.created > low ?? .min {
                return
            }
            let now = Date().milliseconds
            var created: Int64?
            if let high, let low {
                let middle = low + (high - low) / 2
                created = middle > low && middle < high ? middle : nil
            } else if let low {
                created = max(low + 1, now)
            } else if let high {
                created = high - 1 > 0 ? high - 1 : nil
            } else {
                created = now
            }
            if let created {
                if try Tags.update(db, current.id, name: current.name, created: created) {
                    try CloudStore.markDirty(db, .tag(current.id))
                }
                return
            }
            var ordered = others
            ordered.insert(current, at: place)
            let first = max(others.first?.created ?? 0, now)
            for (index, item) in ordered.enumerated() {
                let value = first - Int64(index) * Self.tagSpacing
                if item.created != value, try Tags.update(db, item.id, name: item.name, created: value) {
                    try CloudStore.markDirty(db, .tag(item.id))
                }
            }
        }
    }

    @discardableResult
    public func renameTag(_ tag: String, to name: String) throws -> TagRenameOutcome {
        let name = Tags.normalised(name)
        guard !name.isEmpty else { return .unchanged }
        let result: (outcome: TagRenameOutcome, invalidated: [String]) = try write { db in
            guard let id = try Tags.id(db, named: Tags.normalised(tag)) else { return (.unchanged, []) }
            if let other = try Tags.id(db, named: name) {
                if other != id {
                    for entry in try Tags.links(db, tagged: id)
                    where try Tags.mergeLink(db, entry.item, other, kind: entry.kind).changed {
                        try CloudStore.markDirty(db, .link(item: entry.item, tag: other))
                    }
                    try CloudStore.markDeleted(db, .tag(id))
                    _ = try Tags.delete(db, id)
                    return (.merged(name: name), [id, other])
                }
                return (.unchanged, [])
            } else if try Tags.update(db, id, name: name) {
                try CloudStore.markDirty(db, .tag(id))
                let autoCount = try Tags.autoCount(db, tagged: id)
                return (.renamed(name: name, autoCount: autoCount), [id])
            }
            return (.unchanged, [])
        }
        for id in result.invalidated {
            tagProfiles.removeValue(forKey: id)
        }
        return result.outcome
    }

    public func autoTagExisting(_ tag: String, refresh: Bool = false) async throws -> AutoTagChange {
        guard let embedder = indexer?.embedder else { return AutoTagChange() }
        let name = Tags.normalised(tag)
        guard !name.isEmpty else { return AutoTagChange() }
        guard let tagID = try await database.read({ try Tags.id($0, named: name) }) else {
            return AutoTagChange()
        }
        let queryText = AutoTagger.queryText(for: name)
        guard !queryText.isEmpty else { return AutoTagChange() }
        let query = try await embedder.embedQuery(queryText)
        guard let unitQuery = Vectors.normalised(query) else { return AutoTagChange() }

        let removed: [Item.ID]
        if refresh {
            removed = try write { db in
                let autoRemoved = try Tags.removeAllAuto(db, tagged: tagID)
                for id in autoRemoved {
                    try CloudStore.markDeleted(db, .link(item: id, tag: tagID))
                }
                let rejectedRemoved = try Tags.removeAllRejected(db, tagged: tagID)
                for id in rejectedRemoved {
                    try CloudStore.markDeleted(db, .link(item: id, tag: tagID))
                }
                return autoRemoved
            }
        } else {
            removed = []
        }

        let found = try await database.read { db in
            try AutoTagger.matchesForTag(db, tagID: tagID, name: name, query: unitQuery, embedder: embedder)
        }
        let added: [Item.ID]
        if found.items.isEmpty {
            added = []
        } else {
            added = try write { db in
                guard try Tags.tag(db, tagID)?.name == name else { return [] }
                var inserted: [Item.ID] = []
                for id in found.items where try Items.exists(db, id) && !Items.isTrashed(db, id) {
                    if try Tags.link(db, id, tagID, kind: .auto) {
                        try CloudStore.markDirty(db, .link(item: id, tag: tagID))
                        inserted.append(id)
                    }
                }
                return inserted
            }
        }
        if canReuseTagProfiles(for: embedder) {
            tagProfiles[tagID] = AutoTagger.TagProfile(
                id: tagID, name: name, query: unitQuery,
                textStats: found.textStats, pictureStats: found.pictureStats, centre: found.centre, embeddedCount: found.embeddedCount
            )
            await tagProfileCache?.save(tagProfiles, for: embedder)
        }
        return AutoTagChange(added: added, removed: removed)
    }

    public func removeAutoTags(from tag: String) throws -> [Item.ID] {
        let name = Tags.normalised(tag)
        guard !name.isEmpty else { return [] }
        return try write { db in
            guard let tagID = try Tags.id(db, named: name) else { return [] }
            let removed = try Tags.removeAllAuto(db, tagged: tagID)
            for id in removed {
                try CloudStore.markDeleted(db, .link(item: id, tag: tagID))
            }
            return removed
        }
    }

    public func undoAutoTag(_ change: AutoTagChange, for tag: String) throws {
        let name = Tags.normalised(tag)
        guard !name.isEmpty, !change.isEmpty else { return }
        try write { db in
            guard let tagID = try Tags.id(db, named: name) else { return }
            for id in change.added {
                if try Tags.unlinkAuto(db, id, tagID) {
                    try CloudStore.markDeleted(db, .link(item: id, tag: tagID))
                }
            }
            for id in change.removed where try Items.exists(db, id) {
                if try Tags.link(db, id, tagID, kind: .auto) {
                    try CloudStore.markDirty(db, .link(item: id, tag: tagID))
                }
            }
        }
    }

    public func setKind(_ kind: Item.Kind, of id: Item.ID) throws {
        try change(id) { try $0.setKind(kind) }
    }

    static let pinSpacing = 1024.0

    public func pin(_ id: Item.ID) throws {
        try write { db in
            let last = try Items.lastPin(db) ?? 0
            try change(db, id) { doc in
                guard try !doc.item.isPinned else { return }
                try doc.setPin(max(last + 1, Double(Date().milliseconds)))
            }
        }
    }

    public func movePin(_ id: Item.ID, after previous: Item.ID? = nil, before next: Item.ID? = nil) throws {
        try write { db in
            let pins = try Items.pins(db)
            let others = pins.filter { $0.id != id }
            let place = others.firstIndex { $0.id == next }
                ?? others.firstIndex { $0.id == previous }.map { $0 + 1 }
                ?? others.count
            let lower = place > 0 ? others[place - 1].pin : nil
            let upper = place < others.count ? others[place].pin : nil
            if let current = pins.first(where: { $0.id == id })?.pin,
               current > lower ?? -.infinity, current < upper ?? .infinity {
                return
            }
            let now = Double(Date().milliseconds)
            var pin: Double?
            if let lower, let upper {
                let middle = lower + (upper - lower) / 2
                pin = middle > lower && middle < upper ? middle : nil
            } else if let lower {
                pin = max(lower + 1, now)
            } else if let upper {
                pin = upper - 1 > 0 ? upper - 1 : nil
            } else {
                pin = now
            }
            if let pin {
                try change(db, id) { try $0.setPin(pin) }
                return
            }
            guard try Items.exists(db, id) else {
                throw LibraryError.unknownItem(id)
            }
            var ordered = others.map(\.id)
            ordered.insert(id, at: place)
            let last = max(others.last?.pin ?? 0, now)
            for (index, item) in ordered.enumerated() {
                try change(db, item) { try $0.setPin(last - Double(ordered.count - 1 - index) * Self.pinSpacing) }
            }
        }
    }

    public func unpin(_ id: Item.ID) throws {
        try change(id) { try $0.setPin(nil) }
    }

    public func trash(_ ids: [Item.ID], at date: Date = Date()) throws {
        let unreadable = try write { db in
            try Set(ids).filter { id in
                guard try Items.exists(db, id) else { return false }
                do {
                    try change(db, id) { try $0.setTrashed(date) }
                    return false
                } catch LibraryError.corrupt {
                    return true
                }
            }
        }
        try delete(Array(unreadable))
    }

    public func restore(_ ids: [Item.ID]) throws {
        try write { db in
            for id in Set(ids) where try Items.exists(db, id) {
                try change(db, id) { try $0.setTrashed(nil) }
            }
        }
    }

    public nonisolated func trashed() async throws -> [Item] {
        try await database.read(Items.trashed)
    }

    func deleteExpired(at now: Date = Date()) throws {
        try write { try UndoableEdits.deleteExpired($0, at: now) }
        try delete(try database.read { try Items.trashed($0, before: now.addingTimeInterval(-UnusedImages.keptFor)) })
    }

    public func delete(_ id: Item.ID) throws {
        let files = try write { db in
            let files = try Files.stored(db, item: id)
            try CloudStore.markDeleted(db, .item(id))
            try Items.delete(db, id)
            return files
        }
        removeFiles(files)
    }

    public func delete(_ ids: [Item.ID]) throws {
        guard !ids.isEmpty else { return }
        var seen = Set<Item.ID>()
        let unique = ids.filter { seen.insert($0).inserted }
        let files = try write { db in
            var stored: [FileID] = []
            for id in unique {
                stored.append(contentsOf: try Files.stored(db, item: id))
                try CloudStore.markDeleted(db, .item(id))
                try Items.delete(db, id)
            }
            return stored
        }
        removeFiles(files)
    }

    public nonisolated func state(of id: Item.ID) async throws -> (text: String, version: Data)? {
        try await read { try Items.state($0, id) }
    }

    @discardableResult
    public func save(
        _ text: String, of id: Item.ID, basedOn version: Data
    ) throws -> (text: String, version: Data, typedVersion: Data) {
        try write { try save($0, text, of: id, basedOn: version) }
    }

    private func save(
        _ db: Database, _ text: String, of id: Item.ID, basedOn version: Data
    ) throws -> (text: String, version: Data, typedVersion: Data) {
        let (doc, stored) = try Docs.load(db, id, author: author)
        let typedVersion: Data
        if version != stored.version, let fork = doc.fork(at: version) {
            try fork.edit(text)
            typedVersion = try doc.merge(fork) ? fork.version : doc.version
        } else {
            try doc.edit(text)
            typedVersion = doc.version
        }
        if doc.version != stored.version {
            try Docs.save(db, doc, over: stored)
            try CloudStore.markDirty(db, .item(id))
        }
        return (try doc.item.text, doc.version, typedVersion)
    }

    package func edit(_ text: String, of id: Item.ID, basedOn version: Data, at date: Date = Date()) throws {
        try write { db in
            guard let current = try Items.state(db, id) else { throw LibraryError.unknownItem(id) }
            let saved = try save(db, text, of: id, basedOn: version)
            if saved.version != current.version {
                try UndoableEdits.add(
                    db, id, before: current.text, versionBefore: current.version, versionAfter: saved.version, at: date
                )
            }
        }
    }

    package static let undoableEdits = UndoableEdits.keptPerItem

    package func undoEdit(of id: Item.ID) throws -> (before: String, after: String, left: Int)? {
        try write { db in
            guard let edit = try UndoableEdits.latest(db, id) else { return nil }
            let (doc, stored) = try Docs.load(db, id, author: author)
            let before = try doc.item.text
            guard try doc.undo(edit, from: stored.version) else {
                try UndoableEdits.removeAll(db, id)
                return nil
            }
            if doc.version != stored.version {
                try Docs.save(db, doc, over: stored)
                try CloudStore.markDirty(db, .item(id))
            }
            try UndoableEdits.remove(db, edit)
            let after = try doc.item.text
            if let earlier = try UndoableEdits.latest(db, id) {
                if after == edit.before, let past = doc.history(at: edit.versionBefore), try past.undo(earlier, from: past.version) {
                    try UndoableEdits.rebase(db, earlier, before: try past.item.text, versionAfter: doc.version)
                } else {
                    try UndoableEdits.removeAll(db, id)
                }
            }
            return (before, after, try UndoableEdits.count(db, id))
        }
    }

    public nonisolated func version(of id: Item.ID) async throws -> Data? {
        try await read { try Items.version($0, id) }
    }

    public nonisolated func item(_ id: Item.ID) async throws -> Item {
        guard let item = try await database.read({ try Items.get($0, id) }) else {
            throw LibraryError.unknownItem(id)
        }
        return item
    }

    package nonisolated func ids(startingWith start: String, trashed: Bool = false) async throws -> [Item.ID] {
        try await database.read { try Items.ids($0, startingWith: start, trashed: trashed, limit: 5) }
    }

    public nonisolated func importedAssets() async throws -> Set<String> {
        try await database.read(Items.assets)
    }

    public nonisolated func importedCloudAssets() async throws -> Set<String> {
        try await database.read(Items.cloudAssets)
    }

    public nonisolated func sources(of id: Item.ID) async throws -> [SourceLink] {
        try await read { try Docs.load($0, id, author: self.author).doc.sources }
    }

    public nonisolated func items(
        before: Item? = nil, limit: Int = 50, tagged tag: String? = nil, kinds: [Item.Kind] = [], origin: String? = nil,
        previewOnly: Bool = false
    ) async throws -> [Item] {
        try await items(
            before: before, limit: limit, filter: ItemFilter(tag: tag, kinds: kinds, origin: origin), previewOnly: previewOnly
        )
    }

    package nonisolated func items(
        before: Item? = nil, limit: Int, filter: ItemFilter, previewOnly: Bool = false
    ) async throws -> [Item] {
        try await database.read {
            try Items.list($0, before: before, limit: max(limit, 0), filter: filter, previewOnly: previewOnly)
        }
    }

    package nonisolated func count(before: Item? = nil, filter: ItemFilter) async throws -> Int {
        try await database.read { try Items.count($0, before: before, filter: filter) }
    }

    package nonisolated func origins() async throws -> [(name: String, count: Int)] {
        try await database.read(Items.origins)
    }

    package nonisolated func searchExactly(
        _ phrase: String, limit: Int, filter: ItemFilter
    ) async throws -> (hits: [SearchHit], total: Int) {
        try await database.read { try ExactSearch.matches($0, phrase, filter: filter, limit: limit) }
    }

    public nonisolated func createdTags() async throws -> [String] {
        try await database.read { try Tags.created($0) }
    }

    public nonisolated func tagInfos() async throws -> [TagInfo] {
        try await database.read { try Tags.infos($0) }
    }

    public func search(
        _ query: String, limit: Int = 30, tagged tag: String? = nil, kinds: [Item.Kind] = [], origin: String? = nil
    ) async throws -> [SearchHit] {
        try await search(query, limit: limit, filter: ItemFilter(tag: tag, kinds: kinds, origin: origin))
    }

    package func search(_ query: String, limit: Int, filter: ItemFilter) async throws -> [SearchHit] {
        let embedder = indexer?.embedder
        var meaning: [Float]?
        if let embedder, !query.allSatisfy(\.isWhitespace) {
            do {
                meaning = try await embedSearchQuery(query, with: embedder)
            } catch {
                log.error("could not embed the search: \(String(describing: error), privacy: .public)")
            }
        }
        return try await searchDatabase(query, limit: limit, filter: filter, embedder: embedder, meaning: meaning)
    }

    public nonisolated func searchText(
        _ query: String, limit: Int = 30, tagged tag: String? = nil, kinds: [Item.Kind] = [], origin: String? = nil
    ) async throws -> [SearchHit] {
        try await searchDatabase(
            query, limit: limit, filter: ItemFilter(tag: tag, kinds: kinds, origin: origin), embedder: nil, meaning: nil
        )
    }

    public func searchMeaning(
        _ query: String, limit: Int = 30, tagged tag: String? = nil, kinds: [Item.Kind] = [], origin: String? = nil
    ) async throws -> [SearchHit] {
        let filter = ItemFilter(tag: tag, kinds: kinds, origin: origin)
        let limit = max(limit, 0)
        guard limit > 0, !query.allSatisfy(\.isWhitespace), let embedder = indexer?.embedder else { return [] }
        let meaning: [Float]
        do {
            meaning = try await embedSearchQuery(query, with: embedder)
        } catch {
            log.error("could not embed the search: \(String(describing: error), privacy: .public)")
            return []
        }
        return try await database.read { db in
            var hits: [SearchHit] = []
            let near = try Vectors.nearest(db, to: meaning, model: embedder.model, filter: filter, limit: limit)
            for match in embedder.relevant(near) {
                guard let item = try Items.get(db, match.item) else { continue }
                let text = try match.filePage.map { try Files.text(db, of: $0) ?? "" } ?? item.text
                let snippet = Ranking.passage(text, start: match.start, end: match.end)
                hits.append(SearchHit(item: item, snippet: snippet, place: MatchPlace(match)))
            }
            return hits
        }
    }

    private func embedSearchQuery(_ query: String, with embedder: TextEmbedder) async throws -> [Float] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = queryEmbeddings.firstIndex(where: { $0.model == embedder.model && $0.query == key }) {
            let entry = queryEmbeddings.remove(at: index)
            queryEmbeddings.append(entry)
            return entry.vector
        }
        let vector = try await embedder.embedQuery(key)
        queryEmbeddings.removeAll { $0.model == embedder.model && $0.query == key }
        queryEmbeddings.append((model: embedder.model, query: key, vector: vector))
        if queryEmbeddings.count > 16 {
            queryEmbeddings.removeFirst(queryEmbeddings.count - 16)
        }
        return vector
    }

    private nonisolated func searchDatabase(
        _ query: String, limit: Int, filter: ItemFilter, embedder: TextEmbedder?, meaning: [Float]?
    ) async throws -> [SearchHit] {
        let limit = max(limit, 0)
        return try await database.read { db in
            func words(_ terms: [String], every: Bool) throws -> [[(item: Item.ID, snippet: String, page: FilePage?)]] {
                try [false, true].map {
                    try TextIndex.matches(db, terms, everyWord: every, inFiles: $0, filter: filter, limit: limit * 2)
                }
            }
            let terms = TextIndex.terms(query)
            let everyWord = try words(terms, every: true)
            let someWords = try words(terms.count > 1 ? TextIndex.uncommon(db, terms) : [], every: false)
            var passages: [Item.ID: VectorMatch] = [:]
            var similar: [Item.ID] = []
            if let embedder, let meaning {
                let near = try Vectors.nearest(db, to: meaning, model: embedder.model, filter: filter, limit: limit * 2)
                for match in embedder.relevant(near) {
                    passages[match.item] = match
                    similar.append(match.item)
                }
            }
            let snippets = Dictionary(
                (everyWord + someWords).joined().map { ($0.item, (text: $0.snippet, page: $0.page)) }, uniquingKeysWith: { first, _ in first }
            )
            let best = Ranking.merge(everyWord.map { $0.map(\.item) } + [similar], limit: limit)
            let rest = Ranking.merge(someWords.map { $0.map(\.item) }, limit: limit).filter { !best.contains($0) }
            return try (best + rest).prefix(limit).compactMap { id in
                guard let item = try Items.get(db, id) else { return nil }
                if let snippet = snippets[id], !snippet.text.isEmpty {
                    let captured = try snippet.page.flatMap { try Files.text(db, of: $0) }
                    let place = MatchPlace(snippet: snippet.text, item: item, page: snippet.page, captured: captured)
                    return SearchHit(item: item, snippet: snippet.text, place: place)
                }
                let passage = try passages[id].map { match in
                    let text = try match.filePage.map { try Files.text(db, of: $0) ?? "" } ?? item.text
                    return Ranking.passage(text, start: match.start, end: match.end)
                }
                return SearchHit(item: item, snippet: passage ?? "", place: passages[id].map(MatchPlace.init))
            }
        }
    }

    public var embedder: TextEmbedder? {
        indexer?.embedder
    }

    private func canReuseTagProfiles(for embedder: TextEmbedder) -> Bool {
        embeddingModel == embedder.model && embedsPictures == (embedder.embedPictures != nil)
    }

    package func startReading(recognize: @escaping @Sendable (CGImage) async throws -> String = CatchEncoder.readText(in:)) async {
        guard reader == nil else { return }
        let next = FileReader(library: self, recognize: recognize)
        reader = next
        await next.start(listeningTo: updates())
    }

    public func startEmbedding(
        with embedder: TextEmbedder, quiet: Duration = .zero, whileOpen: Duration = .seconds(60)
    ) async {
        await startReading()
        let old = indexer
        let next = Indexer(library: self, embedder: embedder, quiet: quiet, whileOpen: whileOpen)
        let reload = !canReuseTagProfiles(for: embedder)
        indexer = next
        if reload { tagProfiles.removeAll() }
        queryEmbeddings.removeAll()
        await old?.stop()
        if reload, let tagProfileCache {
            let cached = await tagProfileCache.load(for: embedder)
            guard indexer === next else { return }
            tagProfiles.merge(cached) { current, _ in current }
        }
        if embedder.embedPictures != nil {
            do {
                try await database.write { db in
                    try Items.queueMissingPictures(db, model: embedder.model)
                }
            } catch {
                log.error("could not queue missing picture vectors: \(error.localizedDescription, privacy: .public)")
            }
        }
        guard indexer === next else {
            await next.stop()
            return
        }
        await next.start(listeningTo: updates())
        announce()
    }

    public nonisolated func releaseMemory() {
        database.releaseMemory()
    }

    public func flushEmbedding() async {
        await indexer?.flush()
    }

    public func startSync(cloudKitContainer: String, automaticallySync: Bool = true) throws {
        sync = try Sync(database: database, containerID: cloudKitContainer, automaticallySync: automaticallySync, library: self)
    }

    public func syncNow() async throws {
        guard let sync else { return }
        try await keepAwake("Syncing the library") { try await sync.syncNow() }
    }

    package func pushChanges() async throws -> Bool {
        guard let sync else { return false }
        return try await keepAwake("Uploading changes") {
            try await sync.sendNow()
            return try await cloudPending() == CloudChanges()
        }
    }

    private static func version(_ database: DatabasePool) throws -> Int64 {
        try database.writeWithoutTransaction { db in
            try Int64.fetchOne(db, sql: "PRAGMA data_version")!
        }
    }

    package func refreshSharedChanges() throws {
        let current = try Self.version(database)
        guard current != dataVersion else { return }
        if sync != nil || syncObserver != nil {
            enqueueSync(try database.read(Cloud.pending))
        }
        dataVersion = current
        announce()
    }

    public nonisolated func appIcon(for app: String) async throws -> Data? {
        try await database.read { try AppIconStore.icon($0, of: app) }
    }

    public nonisolated func appsWithoutIcon() async throws -> [String] {
        try await database.read(AppIconStore.missing)
    }

    public func setAppIcon(_ icon: Data, for app: String) throws -> Bool {
        try write { db in
            for id in try AppIconStore.items(db, from: app) {
                do {
                    try change(db, id) { try $0.setAppIcon(icon) }
                    return true
                } catch LibraryError.corrupt {
                    continue
                }
            }
            return false
        }
    }

    public func updates() -> AsyncStream<Void> {
        let (stream, listener) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        listener.yield()
        listeners.append(listener)
        return stream
    }

    @discardableResult
    public func addFile(
        to item: Item.ID, name: String, type: String, contents: URL? = nil, preview: Data? = nil
    ) throws -> FileID {
        let id = FileID()
        do {
            try write { db in
                guard try Items.exists(db, item) else {
                    throw LibraryError.unknownItem(item)
                }
                let size = try contents.map { try copy($0, to: location(id)) }
                try Files.insert(db, id, item: item, name: name, type: type, size: size, preview: preview)
                if try Files.picture(db, of: item)?.file == id {
                    try Items.fileChanged(db, id, at: Date())
                }
                try CloudStore.markDirty(db, .file(id), parent: .item(item))
            }
        } catch {
            remove(location(id))
            throw error
        }
        return id
    }

    private func fileNames(of item: Item.ID) throws -> Set<String> {
        try Set(database.read { try Files.of($0, item: item, location: self.location) }.map(\.name))
    }

    public func addPicture(_ picture: EncodedCatch, to item: Item.ID) async throws -> String {
        let name = try NotePicture.name(for: picture.type, besides: fileNames(of: item))
        try addFile(to: item, name: name, type: picture.type.identifier, contents: picture.file)
        return name
    }

    public func copyPicture(_ file: FileID, to item: Item.ID) async throws -> String {
        guard let stored = try await database.read({ try Files.file($0, file) }) else { throw LibraryError.unknownFile(file) }
        guard let source = try await files(of: stored.item).first(where: { $0.id == file }) else { throw LibraryError.unknownFile(file) }
        let contents: URL? = if case .local(let url, _) = source.contents { url } else { nil }
        let name = try NotePicture.name(for: UTType(stored.type) ?? .heic, besides: fileNames(of: item))
        let copy = try addFile(to: item, name: name, type: stored.type, contents: contents, preview: source.preview)
        if let crop = stored.crop {
            try setCrop(crop, of: copy)
        }
        return name
    }

    public nonisolated func files(of item: Item.ID) async throws -> [FileInfo] {
        try await database.read { try Files.of($0, item: item, location: self.location) }
    }

    public nonisolated func files(of items: [Item.ID]) async throws -> [Item.ID: [FileInfo]] {
        guard !items.isEmpty else { return [:] }
        return try await database.read { db in
            var result: [Item.ID: [FileInfo]] = [:]
            result.reserveCapacity(items.count)
            for id in items {
                let list = try Files.of(db, item: id, location: self.location)
                if !list.isEmpty {
                    result[id] = list
                }
            }
            return result
        }
    }

    package nonisolated func primaryImages(of items: [Item.ID]) async throws -> [Item.ID: FileInfo] {
        try await database.read { db in
            var result: [Item.ID: FileInfo] = [:]
            result.reserveCapacity(items.count)
            for id in items {
                result[id] = try Files.primaryImage(db, of: id, location: self.location)
            }
            return result
        }
    }

    public func setText(_ text: String, of file: FileID, page: Int = 0) throws {
        try write { db in
            guard let stored = try Files.file(db, file) else {
                throw LibraryError.unknownFile(file)
            }
            try change(db, stored.item) { try $0.setFileText(text, of: file, page: page) }
        }
    }

    func beginReading(_ unread: UnreadFile) throws {
        try write(announcing: false, syncing: false) { db in
            guard try Files.exists(db, unread.file) else { return }
            try unread.begin(db)
        }
    }

    func cancelReading(_ unread: UnreadFile) throws {
        try write(announcing: false, syncing: false) { db in
            guard try Files.exists(db, unread.file) else { return }
            try unread.cancel(db)
        }
    }

    func save(_ read: ReadPages, of unread: UnreadFile) throws {
        try write(announcing: unread.isNew || !read.text.isEmpty) { db in
            guard try Files.exists(db, unread.file) else { return }
            if !read.text.isEmpty {
                try change(db, unread.item) { doc in
                    for (page, text) in read.text {
                        try doc.setFileText(text, of: unread.file, page: page)
                    }
                }
            }
            try unread.save(db, read)
        }
    }

    public nonisolated func text(of file: FileID) async throws -> [Int: String] {
        try await database.read { try Files.text($0, of: file) }
    }

    package nonisolated func capturedPreviews(of items: [Item.ID]) async throws -> [Item.ID: String] {
        guard !items.isEmpty else { return [:] }
        return try await database.read { try Files.capturedPreviews($0, of: items) }
    }

    package nonisolated func fileNames(of items: [Item.ID]) async throws -> [Item.ID: String] {
        guard !items.isEmpty else { return [:] }
        return try await database.read { try Files.originalNames($0, of: items) }
    }

    public nonisolated func capturedText(of item: Item.ID, preferred: FileID?) async throws -> (file: FileID, text: String)? {
        try await database.read { db in
            let parts = try Files.parts(db, of: item)
            let match = parts.first { $0.filePage?.file == preferred } ?? parts.first
            guard let file = match?.filePage?.file else { return nil }
            return (file, try Files.readableText(db, of: file))
        }
    }

    func removeFile(_ file: FileID) throws {
        let removed = try write { db in
            guard let stored = try Files.file(db, file) else { return false }
            let wasPrimary = try Files.picture(db, of: stored.item)?.file == file
            guard try Files.delete(db, file) else { return false }
            if wasPrimary { try Items.setEmbedded(db, stored.item, model: nil) }
            try CloudStore.markDeleted(db, .file(file))
            try change(db, stored.item) { try $0.removeFileText(of: file) }
            return true
        }
        if removed {
            removeFiles([file])
        }
    }

    @discardableResult
    func sweepUnusedImages(at now: Date = Date(), deleting: Bool) async throws -> [FileID] {
        let unused = try await database.read(UnusedImages.all)
        let expired = try write(announcing: false, syncing: false) { db in
            try UnusedImages.mark(db, unused, at: now)
            return deleting ? try UnusedImages.expired(db, at: now) : []
        }
        var removed: [FileID] = []
        for file in expired where try removeIfUnused(file) {
            removed.append(file.id)
        }
        if !removed.isEmpty {
            log.notice("removed \(removed.count) images no longer used in their notes")
        }
        return removed
    }

    private func removeIfUnused(_ file: StoredFile) throws -> Bool {
        guard editors[file.item] == nil else { return false }
        let isUnused = try database.read { db in
            guard try UnusedImages.of(db, item: file.item).contains(file.id),
                  let doc = try? Docs.load(db, file.item, author: author).doc
            else { return false }
            let pages = doc.fileText.values.flatMap(\.values)
            return !pages.contains { $0.contains(file.name) }
        }
        if isUnused {
            try removeFile(file.id)
        }
        return isUnused
    }

    public func setCrop(_ crop: Crop?, of file: FileID) throws {
        try write { db in
            guard let stored = try Files.file(db, file) else {
                throw LibraryError.unknownFile(file)
            }
            if try Files.setCrop(db, crop, of: file) {
                try CloudStore.markDirty(db, .file(file), parent: .item(stored.item))
                try Items.fileChanged(db, file, at: Date())
            }
        }
    }

    @concurrent
    nonisolated func picture(_ file: FileID, crop: Crop?) async -> CGImage? {
        Thumbnails.render(location(file), crop: crop, maxSide: Indexer.pictureSide)
    }

    public nonisolated func setThumbnailWritingPaused(_ paused: Bool) {
        let writer = thumbnailWriter
        Task(priority: .utility) {
            await writer.setPaused(paused)
        }
    }

    @concurrent
    public nonisolated func thumbnail(of file: FileID, maxSide: Int) async throws -> CGImage? {
        guard maxSide > 0 else { return nil }
        let (exists, crop) = try await database.read { db in try Files.lookupCrop(db, of: file) }
        guard exists else {
            throw LibraryError.unknownFile(file)
        }
        let region = crop.map { "\($0.x)-\($0.y)-\($0.width)-\($0.height)" } ?? "whole"
        let prefix = "\(file.rawValue)-\(maxSide)-"
        let stem = thumbnailsDirectory.appendingPathComponent(prefix + region)
        let isCached = maxSide <= Thumbnails.largestCachedSide
        if isCached {
            for kind in Thumbnails.cached {
                let candidate = stem.appendingPathExtension(kind.ending)
                if FileManager.default.fileExists(atPath: candidate.path), let image = Thumbnails.image(at: candidate) {
                    return image
                }
            }
        }
        let source = location(file)
        if crop == nil, Thumbnails.fitsOriginal(source, maxSide: maxSide), let image = Thumbnails.image(at: source) {
            return image
        }
        guard let image = Thumbnails.render(source, crop: crop, maxSide: maxSide) else {
            if FileManager.default.fileExists(atPath: source.path) {
                log.error("could not make a thumbnail of \(file.rawValue, privacy: .public)")
            }
            return nil
        }
        if isCached {
            let directory = thumbnailsDirectory
            let writer = thumbnailWriter
            let db = database
            Task(priority: .utility) {
                await writer.enqueue {
                    let stillMatches = (try? await db.read { db in
                        let lookup = try Files.lookupCrop(db, of: file)
                        return lookup.exists && lookup.crop == crop
                    }) == true
                    guard stillMatches, FileManager.default.fileExists(atPath: source.path),
                          let encoded = autoreleasepool(invoking: { Thumbnails.encode(image) })
                    else { return }
                    let cached = stem.appendingPathExtension(Thumbnails.fileExtension(for: encoded.type))
                    if crop != nil {
                        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
                        where name.hasPrefix(prefix) && name != cached.lastPathComponent {
                            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
                        }
                    } else {
                        for kind in Thumbnails.cached {
                            let other = stem.appendingPathExtension(kind.ending)
                            if other.lastPathComponent != cached.lastPathComponent,
                               FileManager.default.fileExists(atPath: other.path) {
                                try? FileManager.default.removeItem(at: other)
                            }
                        }
                    }
                    try? encoded.data.write(to: cached, options: .atomic)
                }
            }
        }
        return image
    }

    @concurrent
    public nonisolated func thumbnailData(of file: FileID, maxSide: Int, reusing: Bool = true) async throws -> EncodedImage? {
        guard maxSide > 0 else { return nil }
        let (exists, crop) = try await database.read { db in (try Files.exists(db, file), try Files.crop(db, of: file)) }
        guard exists else {
            throw LibraryError.unknownFile(file)
        }
        if crop == nil, let original = Thumbnails.original(location(file), fitting: maxSide) {
            return original
        }
        let region = crop.map { "\($0.x)-\($0.y)-\($0.width)-\($0.height)" } ?? "whole"
        let prefix = "\(file.rawValue)-\(maxSide)-"
        let stem = thumbnailsDirectory.appendingPathComponent(prefix + region)
        let isCached = maxSide <= Thumbnails.largestCachedSide
        if reusing, isCached {
            for kind in Thumbnails.cached {
                if let data = try? Data(contentsOf: stem.appendingPathExtension(kind.ending)), !data.isEmpty {
                    return EncodedImage(data: data, type: kind.type)
                }
            }
        }
        guard let image = Thumbnails.render(location(file), crop: crop, maxSide: maxSide),
              let encoded = Thumbnails.encode(image)
        else {
            if FileManager.default.fileExists(atPath: location(file).path) {
                log.error("could not make a thumbnail of \(file.rawValue, privacy: .public)")
            }
            return nil
        }
        guard isCached else { return encoded }
        let cached = stem.appendingPathExtension(Thumbnails.fileExtension(for: encoded.type))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: thumbnailsDirectory.path)) ?? []
        where name.hasPrefix(prefix) && name != cached.lastPathComponent {
            try? FileManager.default.removeItem(at: thumbnailsDirectory.appendingPathComponent(name))
        }
        try? encoded.data.write(to: cached, options: .atomic)
        return encoded
    }

    func setChunks(_ chunks: [Chunk], model: String, for item: Item.ID, ifPartsAre parts: [Part], pictures: Bool = false) throws -> Bool {
        try Task.checkCancellation()
        return try write(announcing: false) { db in
            guard try Items.parts(db, item, pictures: pictures) == parts else { return false }
            let optionalPicture = pictures ? nil : try Items.optionalPicture(db, item)
            if try Vectors.set(db, item: item, model: model, chunks: chunks),
               Vectors.covers(chunks, parts: parts, optionalPicture: optionalPicture) {
                if chunks.isEmpty {
                    try CloudStore.markDeleted(db, .vectors(item))
                } else {
                    try CloudStore.markDirty(db, .vectors(item))
                }
            }
            try Items.setEmbedded(db, item, model: model)
            return true
        }
    }

    func autoTagIfNew(_ item: Item.ID) async {
        guard let embedder = indexer?.embedder else { return }
        do {
            let snapshot: (alreadyTagged: Bool, enabled: [StoredTag], embeddedCount: Int) = try await database.read { db in
                let already = try Items.isAutoTagged(db, item)
                if already {
                    return (true, [], 0)
                }
                let enabled = try Tags.all(db)
                let count = enabled.isEmpty ? 0 : try AutoTagger.embeddedItemCount(db, model: embedder.model)
                return (false, enabled, count)
            }
            guard !snapshot.alreadyTagged, embeddingModel == embedder.model else { return }

            var profiles: [AutoTagger.TagProfile] = []
            var pendingTags: [(tag: StoredTag, query: [Float])] = []
            for tag in snapshot.enabled {
                if let cached = tagProfiles[tag.id], cached.name == tag.name,
                   abs(snapshot.embeddedCount - cached.embeddedCount) < max(5, cached.embeddedCount / 4) {
                    profiles.append(cached)
                    continue
                }
                let queryText = AutoTagger.queryText(for: tag.name)
                guard !queryText.isEmpty else { continue }
                let vector: [Float]
                if let cached = tagProfiles[tag.id], cached.name == tag.name {
                    vector = cached.query
                } else if let normalised = Vectors.normalised(try await embedder.embedQuery(queryText)) {
                    vector = normalised
                } else {
                    continue
                }
                pendingTags.append((tag, vector))
            }

            if !pendingTags.isEmpty {
                let queries = Dictionary(uniqueKeysWithValues: pendingTags.map { ($0.tag.id, $0.query) })
                let batch = try await database.read { db in
                    try AutoTagger.backgroundStats(db, queries: queries, model: embedder.model)
                }
                for entry in pendingTags {
                    guard let stats = batch.stats[entry.tag.id] else { continue }
                    let profile = AutoTagger.TagProfile(
                        id: entry.tag.id, name: entry.tag.name, query: entry.query,
                        textStats: stats.textStats, pictureStats: stats.pictureStats, centre: batch.centre, embeddedCount: batch.embeddedCount
                    )
                    if canReuseTagProfiles(for: embedder) { tagProfiles[entry.tag.id] = profile }
                    profiles.append(profile)
                }
            }

            let activeProfiles = profiles
            let decision = try await database.read { db in
                try AutoTagger.tagsForNewItem(db, item: item, profiles: activeProfiles, embedder: embedder)
            }
            guard embeddingModel == embedder.model else { return }
            let addedAny: Bool = try decision.eligible && write(announcing: false) { db in
                guard try Items.exists(db, item), try !Items.isAutoTagged(db, item) else { return false }
                try Items.setAutoTagged(db, item)
                var linked = false
                for tagID in decision.tags where try Tags.tag(db, tagID) != nil {
                    if try Tags.link(db, item, tagID, kind: .auto) {
                        try CloudStore.markDirty(db, .link(item: item, tag: tagID))
                        linked = true
                    }
                }
                return linked
            }
            if addedAny {
                announce()
            }
            if !pendingTags.isEmpty, let tagProfileCache, canReuseTagProfiles(for: embedder) {
                let enabled = Set(snapshot.enabled.map(\.id))
                tagProfiles = tagProfiles.filter { enabled.contains($0.key) }
                await tagProfileCache.save(tagProfiles, for: embedder)
            }
        } catch {
            log.error("auto-tagging \(item.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public)")
        }
    }

    nonisolated func chunks(of item: Item.ID, model: String) async throws -> [Chunk] {
        try await database.read { try Vectors.of($0, item: item, model: model) }
    }

    nonisolated func itemsNeedingVectors(
        model: String, pictures: Bool, unchangedSince cutoff: Date, limit: Int
    ) async throws -> [(id: Item.ID, parts: [Part])] {
        try await database.read {
            try Items.needingVectors($0, model: model, pictures: pictures, unchangedSince: cutoff, limit: limit)
        }
    }

    nonisolated func pendingVectors(model: String, pictures: Bool) async throws -> [Items.PendingVector] {
        try await database.read { try Items.pendingVectors($0, model: model, pictures: pictures) }
    }

    package func addDraft(_ text: String, tags: Set<String>) throws -> (item: Item, version: Data) {
        let id = try add(text, tags: tags, kind: .note)
        let created = try database.read { db in
            guard let item = try Items.get(db, id), let version = try Items.version(db, id) else {
                throw LibraryError.unknownItem(id)
            }
            return (item, version)
        }
        beginEditing(id)
        return created
    }

    public func beginEditing(_ id: Item.ID) {
        editors[id, default: 0] += 1
    }

    public func endEditing(_ id: Item.ID) async {
        guard let count = editors[id] else { return }
        if count > 1 {
            editors[id] = count - 1
        } else {
            editors[id] = nil
            await indexer?.wakeUp()
        }
    }

    func openItems() -> Set<Item.ID> {
        Set(editors.keys)
    }

    nonisolated func nearest(
        to query: [Float], model: String, limit: Int = 30, tagged tag: String? = nil
    ) async throws -> [VectorMatch] {
        let filter = ItemFilter(tag: tag, kinds: [], origin: nil)
        return try await database.read { try Vectors.nearest($0, to: query, model: model, filter: filter, limit: limit) }
    }

    nonisolated func document(_ id: Item.ID) async throws -> Data {
        try await read { try Docs.load($0, id, author: self.author).doc.snapshot() }
    }

    func change(_ id: Item.ID, _ body: (ItemDoc) throws -> Void) throws {
        try write { try change($0, id, body) }
    }

    func change(_ db: Database, _ id: Item.ID, _ body: (ItemDoc) throws -> Void) throws {
        let (doc, stored) = try Docs.load(db, id, author: author)
        try body(doc)
        if doc.version != stored.version {
            try Docs.save(db, doc, over: stored)
            try CloudStore.markDirty(db, .item(id))
        }
    }

    func observeSync(_ observer: (@Sendable (CloudChanges) -> Void)?) {
        syncObserver = observer
    }

    func copyMissingFiles(_ records: [CKRecord]) throws {
        for file in try database.read({ try Cloud.missingFiles($0, records) }) {
            let destination = location(file.id)
            remove(destination)
            try FileManager.default.copyItem(at: file.contents, to: destination)
        }
    }

    func applyFromCloud(_ body: (Database) throws -> Cloud.Outcome) throws -> CloudChanges {
        let outcome = try write(announcing: false, syncing: false, body)
        removeFiles(outcome.removedFiles)
        enqueueSync(outcome.changes)
        if outcome.touched {
            announce()
        }
        return outcome.changes
    }

    nonisolated func read<T: Sendable>(_ body: @Sendable @escaping (Database) throws -> T) async throws -> T {
        try await database.read(body)
    }

    func write<T>(announcing: Bool = true, syncing: Bool = true, _ body: (Database) throws -> T) throws -> T {
        let tracksSync = syncing && (sync != nil || syncObserver != nil)
        let (result, changed, pending) = try database.write { db in
            let before = db.totalChangesCount
            let result = try body(db)
            let changed = db.totalChangesCount != before
            return (result, changed, changed && tracksSync ? try Cloud.pending(db) : nil)
        }
        if let pending {
            enqueueSync(pending)
        }
        if changed && announcing {
            announce()
        }
        return result
    }

    private func enqueueSync(_ changes: CloudChanges) {
        sync?.add(changes)
        syncObserver?(changes)
    }

    func announce() {
        listeners.removeAll { listener in
            if case .terminated = listener.yield() { true } else { false }
        }
    }

    private func removeFiles(_ files: [FileID]) {
        let thumbnails = (try? FileManager.default.contentsOfDirectory(atPath: thumbnailsDirectory.path)) ?? []
        for file in files {
            remove(location(file))
            for name in thumbnails where name.hasPrefix(file.rawValue + "-") {
                remove(thumbnailsDirectory.appendingPathComponent(name))
            }
        }
    }

    nonisolated func location(_ file: FileID) -> URL {
        filesDirectory.appendingPathComponent(file.rawValue)
    }
}

private actor ThumbnailWriter {
    private static let maxQueued = 24
    private var running = false
    private var paused = false
    private var queue: [@Sendable () async -> Void] = []

    func setPaused(_ paused: Bool) {
        self.paused = paused
        if !paused {
            scheduleDrain()
        }
    }

    func enqueue(_ work: @escaping @Sendable () async -> Void) {
        if queue.count >= Self.maxQueued {
            queue.removeFirst()
        }
        queue.append(work)
        if !paused {
            scheduleDrain()
        }
    }

    private func scheduleDrain() {
        guard !running, !paused, !queue.isEmpty else { return }
        running = true
        Task.detached(priority: .utility) {
            await self.drain()
        }
    }

    private func drain() async {
        while !paused, !queue.isEmpty {
            let next = queue.removeFirst()
            await next()
        }
        running = false
    }
}

private func copy(_ source: URL, to destination: URL) throws -> Int64 {
    let source = source.resolvingSymlinksInPath()
    let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values.isRegularFile == true, let size = values.fileSize else {
        throw LibraryError.notAFile(source)
    }
    try FileManager.default.copyItem(at: source, to: destination)
    return Int64(size)
}

private func remove(_ file: URL) {
    do {
        try FileManager.default.removeItem(at: file)
    } catch CocoaError.fileNoSuchFile {
    } catch {
        log.error(
            "could not remove \(file.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)"
        )
    }
}
