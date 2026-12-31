#if DEBUG
import AppKit
import RiverHelperLink
import RiverLibrary
import RiverUI

@MainActor
final class NotchPreview {
    enum Scene: String {
        case search
        case results
        case tagged
        case deleted
        case empty
        case noMatches = "no-matches"
        case unavailable
        case note
        case tagging
        case newNote = "new-note"
        case screenshot
        case long
        case reading
        case link
        case file
    }

    private let scene: Scene
    private var notes: [String: String]
    private var pictures: [String: [HelperPicture]] = [:]
    private var known = NotchPreview.entries + [NotchPreview.link, NotchPreview.file]

    init(scene: Scene) {
        self.scene = scene
        notes = Dictionary(uniqueKeysWithValues: known.map { ($0.id, "# \($0.title)\n\n\($0.excerpt)") })
    }

    var setup: [HelperCommand] {
        [
            .setModelStatus(scene == .unavailable ? .failed : .ready),
            .setUserTags(Self.userTags),
        ]
    }

    func open(in notch: NotchPanelController, bridge: NotchBridge) {
        switch scene {
        case .search, .empty, .unavailable:
            notch.openSearch()
        case .results:
            notch.openSearch()
            bridge.search.query = "essay"
        case .tagged:
            notch.openSearch()
            bridge.toggle("writing")
        case .deleted:
            notch.openSearch()
            notch.delete(LibraryEntry(helper: Self.entries[1]))
        case .noMatches:
            notch.openSearch()
            bridge.search.query = "zebra"
        case .note:
            notch.open(LibraryEntry(helper: Self.entries[0]))
        case .tagging:
            notch.open(LibraryEntry(helper: Self.entries[0]))
            notch.startTagging()
        case .newNote:
            notch.openNewNote()
        case .screenshot:
            notch.open(LibraryEntry(helper: Self.entries[2]))
        case .long:
            notch.open(LibraryEntry(helper: Self.entries[4]))
        case .reading:
            notch.open(LibraryEntry(helper: Self.entries[2]))
            notch.startReading()
        case .link:
            notch.open(LibraryEntry(helper: Self.link))
        case .file:
            notch.open(LibraryEntry(helper: Self.file))
        }
    }

    func reply(to event: HelperEvent) -> [HelperCommand] {
        switch event {
        case .notchSearch(let requestID, let query, let tag, let origin, _):
            if scene == .empty {
                return [.notchSearchResults(requestID: requestID, matches: [], isSearchingMeaning: false)]
            }
            if query.allSatisfy(\.isWhitespace) {
                let found = Self.entries.filter { entry in
                    tag.map(entry.topics.contains) ?? true && origin.map { $0 == entry.app } ?? true
                }
                return [.notchSearchResults(requestID: requestID, matches: found, isSearchingMeaning: false)]
            }
            return [
                .notchSearchResults(
                    requestID: requestID, matches: scene == .noMatches ? [] : Array(Self.entries.prefix(3)),
                    isSearchingMeaning: true
                ),
                .notchSimilarResults(requestID: requestID, similar: Array(Self.entries.suffix(3))),
            ]
        case .notchThumbnail(let requestID, let fileID, let maxSide):
            return [.notchThumbnailResult(requestID: requestID, fileID: fileID, maxSide: maxSide, data: Self.picture(named: fileID))]
        case .notchChange(let requestID, _):
            return [.notchChanged(requestID: requestID, succeeded: true)]
        case .notchImport(let requestID, let paths, _):
            return [.notchImported(requestID: requestID, HelperImport(saved: paths.count, duplicates: 0, failure: nil))]
        case .notchNote(let requestID, let request):
            return [.notchNoteReply(requestID: requestID, answer(request))]
        default:
            return []
        }
    }

    private func answer(_ request: HelperNoteRequest) -> HelperNoteReply {
        let version = Data([1])
        switch request {
        case .load(let id):
            return known.first { $0.id == id }.map { .loaded(detail(of: $0)) } ?? .gone
        case .state(let id):
            return notes[id].map { .text($0, version: version) } ?? .gone
        case .version(let id):
            return notes[id] == nil ? .gone : .version(version)
        case .create(let text, let tags):
            let entry = Self.entry(id: UUID().uuidString, title: Titled(text).title, excerpt: Titled(text).body, tags: tags)
            notes[entry.id] = text
            known.append(entry)
            return .created(entry, text: text, version: version)
        case .save(let id, let text, _):
            notes[id] = text
            return .saved(text, version: version, typedVersion: version)
        case .copyPicture(let id, let file):
            guard let picture = pictures.values.joined().first(where: { $0.file.id == file }) else { return .failed }
            pictures[id, default: []].append(picture)
            return .addedPicture(name: picture.file.name)
        case .addPicture(let id, let path, let type):
            let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try? FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: kept)
            let picture = HelperPicture(
                file: HelperFile(
                    id: UUID().uuidString, name: "image-\(Int(Date().timeIntervalSince1970 * 1000)).heic", type: type,
                    crop: nil, path: kept.path, size: 0
                ),
                width: nil, height: nil
            )
            pictures[id, default: []].append(picture)
            return .addedPicture(name: picture.file.name)
        case .pictures(let id):
            return .pictures(pictures[id] ?? [])
        case .files:
            return .files([])
        case .capturedText(let id, _):
            return .capturedText(Self.captured, fileID: id)
        case .sources(let id):
            guard id == Self.link.id else { return .sources([]) }
            return .sources((1...3).map { HelperSource(title: "Post \($0)", url: URL(string: "https://example.com/\($0)")!) })
        case .makeNote:
            let entry = Self.entry(id: UUID().uuidString, title: "How rivers move sediment", excerpt: Self.captured)
            notes[entry.id] = "# \(entry.title)\n\n\(Self.captured)"
            known.append(entry)
            return .madeNote(entry)
        case .tags(let id):
            return .tags(available: Self.userTags, chosen: id.map { id in Self.entries.first { $0.id == id }?.topics ?? [] })
        case .addTag, .removeTag, .beginEditing, .endEditing:
            return .done
        }
    }

    private func detail(of entry: HelperEntry) -> HelperItemDetail {
        HelperItemDetail(
            entry: entry,
            text: notes[entry.id] ?? "",
            version: Data([1]),
            pictures: [],
            isGone: false
        )
    }

    private static let userTags = ["writing", "reading", "ideas"]

    private static let captured = """
        # How rivers move sediment

        A river carries what it can lift. Faster water lifts **larger grains**, and slower water lets them go again.

        ## Three ways to travel

        - Rolling along the bed
        - Bouncing in short hops
        - Hanging in the water for days

        | Grain | Speed |
        | --- | --- |
        | Sand | 0.3 m/s |
        | Gravel | 1.5 m/s |

        > Every delta is a record of the places upstream that are no longer there.

        The banks bend because the outside of a curve wears away while the inside fills in.
        """

    private static let link = entry(
        id: "link-article", title: "How rivers move sediment", excerpt: "A saved page about channels, banks and deltas.",
        link: URL(string: "https://example.com/rivers"), from: "example.com", app: "Safari", appID: "com.apple.Safari", kind: .link
    )

    private static let file = entry(id: "file-report", title: "Field report", excerpt: "Measurements from the spring.", kind: .file)

    private static let entries: [HelperEntry] = [
        entry(
            id: "note-essay", title: "Ideas for the essay",
            excerpt: "Start with the walk home, not the argument. Keep the second section short.",
            app: "Safari", appID: "com.apple.Safari", tags: ["writing"], isPinned: true
        ),
        entry(
            id: "note-reading", title: "Reading list",
            excerpt: "Three papers on attention, one on memory, and the long piece about maps.", tags: ["reading", "writing"], isPinned: true
        ),
        entry(
            id: "screen-article", title: "How rivers move sediment",
            excerpt: "A captured page about channels, banks and deltas.", link: URL(string: "https://example.com/rivers"),
            from: "example.com", app: "Safari", appID: "com.apple.Safari", picture: "wide", aspect: 1.6, kind: .screen
        ),
        entry(
            id: "note-call", title: "Call notes", excerpt: "Follow up on the draft next week. Ask about the second chapter.",
            tags: ["ideas", "writing"]
        ),
        entry(
            id: "screen-long", title: "A long thread about notebooks",
            excerpt: "Paper, pens and the habit of writing things down.", link: URL(string: "https://example.com/notebooks"),
            from: "example.com", app: "Safari", appID: "com.apple.Safari", picture: "tall", aspect: 0.5, kind: .screen
        ),
        entry(id: "note-short", title: "Groceries", excerpt: "Rice, limes, coffee.", tags: ["writing"]),
    ]

    private static func entry(
        id: String, title: String, excerpt: String, link: URL? = nil, from: String = "", app: String? = nil,
        appID: String? = nil, picture: String? = nil, aspect: Double? = nil, kind: LibraryEntry.Kind = .text, tags: [String] = [],
        isPinned: Bool = false
    ) -> HelperEntry {
        HelperEntry(
            id: id, link: link, from: from, day: "Today", app: app, appID: appID, pictureFileID: picture,
            pictureAspect: aspect, kind: kind.rawValue, title: title, excerpt: excerpt, tags: tags, isSnippet: false,
            topics: tags, isPinned: isPinned
        )
    }

    private static func picture(named name: String) -> Data? {
        let size = name == "tall" ? CGSize(width: 600, height: 1200) : CGSize(width: 960, height: 600)
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor(white: 0.97, alpha: 1).setFill()
            rect.fill()
            NSColor(white: 0.1, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 48, y: 48, width: size.width * 0.6, height: 28), xRadius: 6, yRadius: 6).fill()
            NSColor(white: 0.78, alpha: 1).setFill()
            var y: CGFloat = 112
            var row = 0
            while y < size.height - 48 {
                let width = (size.width - 96) * (row % 4 == 3 ? 0.55 : 1)
                NSBezierPath(roundedRect: NSRect(x: 48, y: y, width: width, height: 12), xRadius: 4, yRadius: 4).fill()
                y += 30
                row += 1
            }
            return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}
#endif
