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
    }

    private let scene: Scene
    private var notes: [String: String]

    init(scene: Scene) {
        self.scene = scene
        notes = Dictionary(uniqueKeysWithValues: Self.entries.map { ($0.id, "# \($0.title)\n\n\($0.excerpt)") })
    }

    var setup: [HelperCommand] {
        [
            .setModelStatus(scene == .unavailable ? .failed : .ready),
            .setUserTags(["writing", "reading", "ideas"]),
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
        case .notchLoadItem(let requestID, let itemID):
            guard let entry = Self.entries.first(where: { $0.id == itemID }) else {
                return [.notchItemDetail(requestID: requestID, detail: nil)]
            }
            return [.notchItemDetail(requestID: requestID, detail: detail(of: entry))]
        case .notchChange(let requestID, _):
            return [.notchChanged(requestID: requestID, succeeded: true)]
        case .notchCreateNote(let requestID, let text):
            let entry = Self.entry(id: UUID().uuidString, title: Titled(text).title, excerpt: Titled(text).body)
            notes[entry.id] = text
            return [.notchItemDetail(requestID: requestID, detail: detail(of: entry))]
        case .notchSaveNote(let requestID, let itemID, let text, let version):
            notes[itemID] = text
            return [.notchNoteSaved(requestID: requestID, itemID: itemID, text: text, version: version)]
        case .notchAddPicture(let requestID, _, let path, let type):
            let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try? FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: kept)
            let picture = HelperPicture(
                name: "image-\(Int(Date().timeIntervalSince1970 * 1000)).heic", fileID: UUID().uuidString, type: type,
                localPath: kept.path, width: nil, height: nil, cropX: nil, cropY: nil, cropWidth: nil, cropHeight: nil
            )
            return [.notchPictureAdded(requestID: requestID, picture: picture)]
        default:
            return []
        }
    }

    private func detail(of entry: HelperEntry) -> HelperItemDetail {
        HelperItemDetail(
            entry: entry,
            text: notes[entry.id] ?? "",
            version: Data([1]),
            pictures: [],
            capturedText: LibraryEntry(helper: entry).kind.isCapture ? "Start with the walk home, not the argument.\nKeep the second section short." : "",
            isGone: false
        )
    }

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
