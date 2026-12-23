import RiverDesign
import RiverEditor
import RiverLibrary
import RiverMacCapture
import RiverPanes
import RiverUI
import SwiftUI

struct BesideNote: Identifiable {
    let entry: LibraryEntry
    var caret: MarkdownEditor.Controller.Place?

    var id: Item.ID {
        entry.id
    }
}

extension PaneLayout {
    static func saved() -> PaneLayout {
        PaneLayout(
            tokens: UserDefaults.standard.stringArray(forKey: PreferenceKey.besideNotes) ?? [],
            widths: UserDefaults.standard.array(forKey: PreferenceKey.besideWidths) as? [Double] ?? []
        )
    }

    func save() {
        UserDefaults.standard.set(tokens, forKey: PreferenceKey.besideNotes)
        UserDefaults.standard.set(widths, forKey: PreferenceKey.besideWidths)
    }
}

struct BesidePane: View {
    let library: Library
    let note: BesideNote
    let tag: String?
    let chrome: ArticleView.Chrome
    let isKey: Bool
    let focusCount: Int
    let isEscapeOn: Bool
    let pick: (String) -> Void
    let openCapture: (() -> Void)?
    @State private var toast = Toast()

    var body: some View {
        ArticleView(
            library: library, entry: note.entry, tag: tag,
            chrome: chrome, keepsEditor: true, isEscapeOn: isEscapeOn, isKey: isKey,
            caret: note.caret, focusCount: focusCount,
            pick: pick, openCapture: openCapture
        )
        .environment(toast)
        .background(Palette.page.ignoresSafeArea())
    }
}
