import RiverGrid
import RiverLibrary

extension LibraryEntry {
    public var card: GridCard {
        GridCard(
            id: id.rawValue, title: title, excerpt: excerpt, image: hasPreview ? picture?.file.rawValue : nil, isTall: isTall,
            tags: tags, topics: topics, appID: appID, hasLink: link != nil, isSnippet: isSnippet, isPinned: isPinned,
            format: hasPreview ? format : nil
        )
    }
}

@MainActor
public final class EntryCards {
    private struct Shown {
        var entries: [LibraryEntry] = []
        var similar: [LibraryEntry] = []
    }

    private static let remembered = 4

    public private(set) var entries: [GridCard] = []
    public private(set) var similar: [GridCard] = []
    private var shown = Shown()
    private var earlier: [Shown] = []

    public init() {}

    public subscript(id: GridCard.ID) -> LibraryEntry? {
        for shown in [shown] + earlier {
            if let entry = shown.entries.first(where: { $0.id.rawValue == id }) ?? shown.similar.first(where: { $0.id.rawValue == id }) {
                return entry
            }
        }
        return nil
    }

    public func show(_ newEntries: [LibraryEntry], similar newSimilar: [LibraryEntry]) {
        let entriesChanged = newEntries != shown.entries
        let similarChanged = newSimilar != shown.similar
        guard entriesChanged || similarChanged else { return }
        earlier.insert(shown, at: 0)
        if earlier.count > Self.remembered {
            earlier.removeLast()
        }
        shown = Shown(entries: newEntries, similar: newSimilar)
        if entriesChanged {
            entries = newEntries.map(\.card)
        }
        if similarChanged {
            similar = newSimilar.map(\.card)
        }
    }
}
