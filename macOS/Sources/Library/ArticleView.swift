import AppKit
import RiverCore
import RiverKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct PreparedArticle {
    let id: UUID
    let entry: LibraryEntry
    let initial: (text: String, version: Data)?
    let isGone: Bool
    let pictures: [String: EditorPicture]
    let webView: EditorWebView?
}

struct ArticleView: View {
    let library: Library
    let entry: LibraryEntry
    let tag: String?
    let isEscapeOn: Bool
    let close: () -> Void
    let pick: (String) -> Void
    private let preparedWebView: EditorWebView?
    @Environment(Toast.self) private var toast
    @State private var draft: Draft
    @State private var controller = MarkdownEditor.Controller()
    @State private var pictures: [String: EditorPicture]
    @State private var arePicturesLoaded: Bool
    @State private var isEditorShown: Bool
    @State private var isAddingTag = false

    private static let column: CGFloat = 660

    init(
        library: Library, entry: LibraryEntry, prepared: PreparedArticle? = nil, tag: String?,
        isEscapeOn: Bool = true, close: @escaping () -> Void, pick: @escaping (String) -> Void
    ) {
        self.library = library
        self.entry = entry
        self.tag = tag
        self.isEscapeOn = isEscapeOn
        self.close = close
        self.pick = pick
        preparedWebView = prepared?.webView
        if let prepared {
            _draft = State(initialValue: Draft(library: library, id: entry.id, initial: prepared.initial, isGone: prepared.isGone))
            _pictures = State(initialValue: prepared.pictures)
            _arePicturesLoaded = State(initialValue: true)
            _isEditorShown = State(initialValue: prepared.webView != nil)
        } else {
            _draft = State(initialValue: Draft(library: library, id: entry.id))
            _pictures = State(initialValue: [:])
            _arePicturesLoaded = State(initialValue: false)
            _isEditorShown = State(initialValue: false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            DetailBar(close: close, isEscapeOn: !isAddingTag) {
                trail
            } actions: {
                EmptyView()
            }
            if draft.isGone {
                ContentUnavailableView("This note is gone", systemImage: "trash")
                    .frame(maxHeight: .infinity)
            } else {
                TagStrip(library: library, entry: entry, picked: tag, isAdding: $isAddingTag, pick: pick)
                    .frame(maxWidth: Self.column, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 32)
                    .padding(.top, 6)
                page
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .background(EscapeKey(isEnabled: isEscapeOn && !isAddingTag, action: close))
        .overlay(alignment: .bottom) {
            if draft.isLoaded && !draft.isGone {
                tools
            }
        }
        .task {
            await draft.follow()
        }
        .task {
            var isFirst = arePicturesLoaded
            for await _ in await library.updates() {
                if isFirst {
                    isFirst = false
                    continue
                }
                await loadPictures()
            }
        }
    }

    private var trail: some View {
        HStack(spacing: 8) {
            if let app = entry.app {
                SourceApp(name: app, bundleID: entry.appID, link: entry.link)
            }
            Text(entry.day)
            if let link = entry.link, let site = entry.site {
                Text("·")
                LinkValue(link: link, site: site)
            }
        }
    }

    private var page: some View {
        ZStack(alignment: .top) {
            MarkdownEditor(
                text: Bindable(draft).body, title: Bindable(draft).title, isLoaded: draft.isLoaded,
                arePicturesLoaded: arePicturesLoaded, pictures: pictures,
                library: library, controller: controller, prepared: preparedWebView
            ) {
                isEditorShown = true
            }
            if !isEditorShown {
                Palette.page
            }
        }
    }

    private var tools: some View {
        HStack(spacing: 8) {
            formatting
            ToolButton(symbol: "square.on.square", help: "Copy text") { copy(draft.text, saying: "Text copied") }
                .padding(5)
                .floating()
        }
        .confirming(toast)
        .padding(.bottom, 20)
    }

    private var formatting: some View {
        HStack(spacing: 2) {
            ToolButton(symbol: "bold", help: "Bold", weight: .regular) { controller.wrap("**") }
            ToolButton(symbol: "italic", help: "Italic") { controller.wrap("*") }
            ToolButton(symbol: "chevron.left.forwardslash.chevron.right", help: "Code") { controller.wrap("`") }
            ToolButton(symbol: "link", help: "Link") { controller.link() }
            BarDivider()
            ToolButton(letter: "H", help: "Heading", weight: .regular) { controller.prefix("## ") }
            ToolButton(symbol: "quote.bubble", help: "Quote") { controller.prefix("> ") }
            ToolButton(symbol: "list.bullet", help: "List") { controller.prefix("- ") }
        }
        .padding(5)
        .floating()
    }

    private func loadPictures() async {
        let found = await Self.pictures(of: entry.id, in: library)
        if found != pictures {
            pictures = found
        }
        arePicturesLoaded = true
    }

    @concurrent
    static func pictures(of item: Item.ID, in library: Library) async -> [String: EditorPicture] {
        let files = (try? await library.files(of: item)) ?? []
        return Dictionary(
            files.filter { UTType($0.type)?.conforms(to: .image) == true }
                .map { ($0.name, EditorPicture(file: $0, size: $0.imageShape()?.size)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func copy(_ string: String, saying message: String) {
        Clipboard.copy(string)
        toast.show(message)
    }
}

@MainActor
enum Clipboard {
    static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    static func copy(_ image: NSImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}
