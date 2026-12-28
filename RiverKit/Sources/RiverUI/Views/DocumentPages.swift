#if os(macOS)
import RiverDesign
import SwiftUI

public struct DocumentPages: View {
    private let session: CaptureSession
    private let margin: CGFloat
    private let isKey: Bool
    @Binding private var isFinding: Bool
    @State private var reader: PDFReader?

    public init(_ session: CaptureSession, margin: CGFloat, isKey: Bool, isFinding: Binding<Bool>) {
        self.session = session
        self.margin = margin
        self.isKey = isKey
        _isFinding = isFinding
    }

    public var body: some View {
        ZStack {
            if let reader {
                PDFPagesView(reader: reader, margin: margin, isKey: isKey, isFinding: $isFinding)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if reader == nil {
                reader = session.openReader()
            }
        }
        .onDisappear {
            if let reader {
                session.close(reader)
            }
            reader = nil
        }
    }
}

private struct PDFPagesView: View {
    let reader: PDFReader
    let margin: CGFloat
    let isKey: Bool
    @Binding var isFinding: Bool
    @State private var panel: Panel?
    @State private var query = ""
    @State private var typedPage = ""
    @State private var pointer: CGPoint?
    @FocusState private var isTypingPage: Bool

    private enum Panel {
        case contents, page
    }

    var body: some View {
        VStack(spacing: 0) {
            if isFinding {
                findBar
                    .transition(.bar(from: .top))
            }
            ReaderPages(reader: reader, margin: margin)
                .overlay(alignment: .bottom) {
                    tools
                        .padding(.bottom, 20)
                        .accessibilityHidden(!isKey)
                        .opacity(isQuiet ? 0 : 1)
                        .allowsHitTesting(!isQuiet)
                        .animation(.easeOut(duration: 0.2), value: isQuiet)
                }
        }
        .onContinuousHover { phase in
            guard case .active(let point) = phase, point != pointer else { return }
            pointer = point
            reader.pointerMoved()
        }
        .background { shortcuts }
        .onAppear {
            if isKey {
                Task { reader.focus() }
            }
        }
        .onChange(of: query) { reader.find(query) }
        .onChange(of: isFinding) {
            if !isFinding {
                query = ""
                reader.endFind()
                reader.focus()
            }
        }
    }

    private var isQuiet: Bool {
        !isKey || (reader.isScrolling && panel == nil && !isFinding)
    }

    private var tools: some View {
        HStack(spacing: Toolbar.itemSpacing) {
            if !reader.chapters.isEmpty {
                ToolButton(symbol: "list.bullet", help: "Contents", isActive: panel == .contents) { toggle(.contents) }
                    .popover(isPresented: showing(.contents), arrowEdge: .top) { contents }
            }
            ToolButton(symbol: "magnifyingglass", help: isFinding ? "Close Find" : "Find in document", isActive: isFinding) {
                withAnimation(.bar) { isFinding.toggle() }
            }
            BarDivider()
            ToolButton(title: "\(reader.page + 1) of \(reader.pageCount)", help: "Go to page", isActive: panel == .page) { toggle(.page) }
                .monospacedDigit()
                .accessibilityValue("Page \(reader.page + 1) of \(reader.pageCount)")
                .popover(isPresented: showing(.page), arrowEdge: .top) { pageField }
            BarDivider()
            ToolButton(symbol: "minus", help: "Zoom out") { reader.zoom(in: false) }
            ToolButton(symbol: "plus", help: "Zoom in") { reader.zoom(in: true) }
        }
        .toolbarGroup()
    }

    private func toggle(_ next: Panel) {
        panel = panel == next ? nil : next
    }

    private func showing(_ wanted: Panel) -> Binding<Bool> {
        Binding {
            panel == wanted
        } set: { isShown in
            if isShown {
                panel = wanted
            } else if panel == wanted {
                panel = nil
            }
        }
    }

    private var chapter: Int? {
        reader.chapters.last { $0.page <= reader.page }?.id
    }

    private var contents: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(reader.chapters) { chapter in
                        ChapterRow(chapter: chapter, isCurrent: chapter.id == self.chapter) {
                            reader.go(toPage: chapter.page)
                            panel = nil
                        }
                        .id(chapter.id)
                    }
                }
                .padding(6)
            }
            .onAppear {
                if let chapter {
                    proxy.scrollTo(chapter, anchor: .center)
                }
            }
        }
        .frame(width: 320, height: min(CGFloat(reader.chapters.count) * ChapterRow.height + 12, 400))
        .frostedPopover()
    }

    private var pageField: some View {
        HStack(spacing: 8) {
            TextField("", text: $typedPage, prompt: Text("\(reader.page + 1)").foregroundStyle(Palette.gray))
                .plainTextInput()
                .focused($isTypingPage)
                .multilineTextAlignment(.center)
                .frame(width: 56, height: Control.height)
                .background(Palette.chip, in: Control.shape)
                .onSubmit(goToTypedPage)
                .accessibilityLabel("Page number")
            Button("Go", action: goToTypedPage)
                .buttonStyle(.prominent)
                .disabled(Int(typedPage) == nil)
        }
        .font(.system(size: 14))
        .padding(12)
        .frostedPopover()
        .onAppear {
            typedPage = ""
            isTypingPage = true
        }
    }

    private func goToTypedPage() {
        guard let page = Int(typedPage.trimmingCharacters(in: .whitespaces)) else { return }
        reader.go(toPage: page - 1)
        panel = nil
    }

    private var findBar: some View {
        HStack(spacing: 2) {
            HStack(spacing: 6) {
                SearchTextField(
                    text: $query, placeholder: "Find in document",
                    onEscape: closeFind, onStep: { reader.step($0) }
                )
                .frame(maxWidth: .infinity)
                if let status {
                    Text(status)
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(Palette.chip, in: TagPill.shape)
            Group {
                Button("Previous match", systemImage: "chevron.up") { reader.step(-1) }
                    .keyboardShortcut(isKey ? KeyboardShortcut("g", modifiers: [.command, .shift]) : nil)
                    .help("Previous match (⇧⌘G)")
                Button("Next match", systemImage: "chevron.down") { reader.step(1) }
                    .keyboardShortcut(isKey ? KeyboardShortcut("g") : nil)
                    .help("Next match (⌘G)")
            }
            .disabled(reader.matchCount == 0)
            .opacity(reader.matchCount == 0 ? 0.4 : 1)
            Button("Close Find", systemImage: "xmark", action: closeFind)
                .help("Close Find (esc)")
        }
        .buttonStyle(.icon(isFilled: false, size: 24, font: .system(size: 12, weight: .medium), corner: 5))
        .font(.system(size: 12))
        .foregroundStyle(Palette.gray)
        .frame(maxWidth: 660)
        .padding(EdgeInsets(top: 0, leading: 20, bottom: 10, trailing: 20))
        .frame(maxWidth: .infinity)
        .background(Palette.page)
    }

    private var status: String? {
        if let match = reader.match {
            return "\(match + 1) of \(reader.matchCount)"
        }
        if query.allSatisfy(\.isWhitespace) { return nil }
        return reader.isSearching ? "Searching" : "No matches"
    }

    private func closeFind() {
        withAnimation(.bar) { isFinding = false }
    }

    private var shortcuts: some View {
        Group {
            Button("Find in document") { withAnimation(.bar) { isFinding.toggle() } }
                .keyboardShortcut(isKey ? KeyboardShortcut("f") : nil)
            Button("Zoom in") { reader.zoom(in: true) }
                .keyboardShortcut(isKey ? KeyboardShortcut("=") : nil)
            Button("Zoom out") { reader.zoom(in: false) }
                .keyboardShortcut(isKey ? KeyboardShortcut("-") : nil)
            Button("Actual size", action: reader.resetZoom)
                .keyboardShortcut(isKey ? KeyboardShortcut("0") : nil)
        }
        .disabled(!isKey)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

private struct ChapterRow: View {
    static let height: CGFloat = 30

    let chapter: PDFReader.Chapter
    let isCurrent: Bool
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Text(chapter.title)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .foregroundStyle(isCurrent ? Palette.ink : Palette.body)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(chapter.page + 1)")
                    .monospacedDigit()
                    .foregroundStyle(Palette.gray)
            }
            .font(.system(size: 13))
            .padding(.leading, 10 + CGFloat(chapter.depth) * 14)
            .padding(.trailing, 10)
            .frame(height: Self.height)
            .background(isHovered ? Palette.chip : .clear, in: Control.shape)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct ReaderPages: NSViewRepresentable {
    let reader: PDFReader
    let margin: CGFloat

    func makeNSView(context: Context) -> ReaderPDFView {
        reader.view.margin = margin
        return reader.view
    }

    func updateNSView(_ view: ReaderPDFView, context: Context) {
        view.margin = margin
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ReaderPDFView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
#endif
