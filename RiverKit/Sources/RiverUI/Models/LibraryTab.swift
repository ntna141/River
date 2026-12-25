import RiverLibrary

public enum LibraryTab: String, CaseIterable, Identifiable {
    case all = "Library"
    case notes = "Notes"
    case docs = "Docs"
    case screens = "Screens"
    case links = "Links"

    public init(kind: Item.Kind?) {
        self = switch kind {
        case nil: .all
        case .note: .notes
        case .doc, .file: .docs
        case .picture: .screens
        case .link: .links
        }
    }

    public var id: Self { self }

    public var kind: Item.Kind? {
        kinds.first
    }

    var kinds: [Item.Kind] {
        switch self {
        case .all: []
        case .notes: [.note]
        case .docs: [.doc, .file]
        case .screens: [.picture]
        case .links: [.link]
        }
    }
}
