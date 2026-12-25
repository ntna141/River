import RiverLibrary

public enum LibraryTab: String, CaseIterable, Identifiable {
    case all = "Library"
    case notes = "Notes"
    case docs = "Docs"
    case files = "Files"
    case screens = "Screens"
    case links = "Links"

    public init(kind: Item.Kind?) {
        self = switch kind {
        case nil: .all
        case .note: .notes
        case .doc: .docs
        case .file: .files
        case .picture: .screens
        case .link: .links
        }
    }

    public var id: Self { self }

    public var kind: Item.Kind? {
        switch self {
        case .all: nil
        case .notes: .note
        case .docs: .doc
        case .files: .file
        case .screens: .picture
        case .links: .link
        }
    }
}
