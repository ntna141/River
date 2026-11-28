import RiverCore
import RiverKit
import SwiftUI

struct ContentView: View {
    let river: River
    @State private var selection: Item.ID?

    var body: some View {
        NavigationSplitView {
            NotesList(library: river.library, selection: $selection)
                .safeAreaInset(edge: .bottom) {
                    ModelStatus(river: river)
                }
                .navigationSplitViewColumnWidth(min: 240, ideal: 320)
        } detail: {
            if let selection {
                NoteView(library: river.library, id: selection)
                    .id(selection)
            } else {
                ContentUnavailableView("No note selected", systemImage: "note.text")
            }
        }
        .frame(minWidth: 700, minHeight: 450)
    }
}
