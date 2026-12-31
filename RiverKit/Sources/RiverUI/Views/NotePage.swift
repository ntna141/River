import RiverDesign
import RiverEditor
import RiverLibrary
import SwiftUI

public struct NotePage: View {
    private let session: NoteSession
    private let joinsTitle: Bool
    private let bottomInset: CGFloat
    private let library: Library?
    private let loadThumbnail: EditorThumbnailLoader?
    private let openCover: (() -> Void)?
    private let shown: (_ isFirst: Bool) -> Void

    public init(
        _ session: NoteSession, joinsTitle: Bool = false, bottomInset: CGFloat = 120, library: Library? = nil,
        loadThumbnail: EditorThumbnailLoader? = nil, openCover: (() -> Void)? = nil,
        shown: @escaping (_ isFirst: Bool) -> Void
    ) {
        self.session = session
        self.joinsTitle = joinsTitle
        self.bottomInset = bottomInset
        self.library = library
        self.loadThumbnail = loadThumbnail
        self.openCover = openCover
        self.shown = shown
    }

    public var body: some View {
        let note = session.note
        ZStack(alignment: .top) {
            MarkdownEditor(
                text: Bindable(note.draft).body, title: Bindable(note.draft).title, joinsTitle: joinsTitle, isLoaded: note.draft.isLoaded,
                arePicturesLoaded: note.arePicturesLoaded, pictures: note.pictures, coverPicture: note.cover,
                openCover: openCover, bottomInset: bottomInset, library: library, loadThumbnail: loadThumbnail,
                addPicture: { await note.addPicture($0) },
                copyPicture: { await note.copyPicture($0) }, controller: session.controller, prepared: session.preparedEditor
            ) {
                let isFirst = !session.isEditorShown
                session.editorShown()
                shown(isFirst)
            }
            if !session.isEditorShown {
                Palette.page
            }
        }
    }
}
