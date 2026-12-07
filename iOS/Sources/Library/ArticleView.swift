import RiverCore
import RiverKit
import SwiftUI
import UIKit

struct ArticleView: View {
    let library: Library
    let entry: LibraryEntry
    let activeTag: String?
    let focusTitle: Bool
    let pick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(Toast.self) private var toast
    @State private var draft: Draft
    @State private var controller = MarkdownEditor.Controller()
    @State private var pictures: [String: EditorPicture] = [:]
    @State private var arePicturesLoaded = false
    @State private var isEditorShown = false
    @State private var isAddingTag = false

    init(
        library: Library,
        entry: LibraryEntry,
        activeTag: String?,
        focusTitle: Bool = false,
        pick: @escaping (String) -> Void
    ) {
        self.library = library
        self.entry = entry
        self.activeTag = activeTag
        self.focusTitle = focusTitle
        self.pick = pick
        _draft = State(initialValue: Draft(library: library, id: entry.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            DetailBar(close: { dismiss() }, horizontalPadding: 16) {
                trail
            } actions: {
                if draft.isLoaded && !draft.isGone && !draft.text.isEmpty {
                    ShareLink(item: draft.text) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .buttonStyle(.icon(isFilled: false))
                }
            }

            if draft.isGone {
                ContentUnavailableView("This note is gone", systemImage: "trash")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TagStrip(library: library, entry: entry, picked: activeTag, isAdding: $isAddingTag, pick: pick)
                    .padding(.horizontal, 20)
                    .padding(.top, 2)
                    .padding(.bottom, 6)
                editor
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .background(InteractivePopEnabler())
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            if draft.isLoaded && !draft.isGone {
                tools
            }
        }
        .task {
            await draft.follow()
        }
        .task {
            for await _ in await library.updates() {
                await loadPictures()
            }
        }
    }

    private var trail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let app = entry.app {
                    SourceApp(name: app, link: entry.link)
                }
                Text(entry.day)
                if let link = entry.link, let site = entry.site {
                    Text("·")
                    LinkValue(link: link, site: site)
                }
            }
        }
    }

    private var coverPicture: String? {
        guard entry.kind == .screen, let fileID = entry.picture?.file else { return nil }
        return pictures.first { $0.value.file.id == fileID }?.key
    }

    private var editor: some View {
        ZStack(alignment: .top) {
            MarkdownEditor(
                text: Bindable(draft).body,
                title: Bindable(draft).title,
                isLoaded: draft.isLoaded,
                arePicturesLoaded: arePicturesLoaded,
                pictures: pictures,
                coverPicture: coverPicture,
                library: library,
                controller: controller,
                prepared: nil
            ) {
                isEditorShown = true
                if focusTitle {
                    controller.focusTitle()
                }
            }
            if !isEditorShown {
                Palette.page
            }
        }
    }

    private var tools: some View {
        HStack(spacing: Toolbar.gap) {
            FormattingToolbar(controller: controller)
            ToolButton(symbol: "square.on.square", help: "Copy text") {
                Clipboard.copy(draft.text)
                toast.show("Text copied")
            }
            .toolbarGroup()
        }
        .confirming(toast)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func loadPictures() async {
        let found = await EditorPicture.pictures(of: entry.id, in: library)
        if found != pictures {
            pictures = found
        }
        arePicturesLoaded = true
    }
}

private struct InteractivePopEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
            navigationController?.interactivePopGestureRecognizer?.delegate = nil
        }
    }
}
