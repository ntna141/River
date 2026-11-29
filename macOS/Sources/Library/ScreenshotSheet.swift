import AppKit
import RiverCore
import RiverKit
import SwiftUI

struct ScreenshotSheet: View {
    private enum Loaded {
        case waiting, ready(CGImage), missing
    }

    private static let side: CGFloat = 320
    private static let inset: CGFloat = 28
    private static let column: CGFloat = 620
    private static let displaySide = 2800
    private static let longestSide = 8192

    let library: Library
    let entry: LibraryEntry
    let picture: LibraryEntry.Picture
    let tag: String?
    let close: () -> Void
    let pick: (String) -> Void
    let createNote: @MainActor (String) async throws -> Void
    let openEditor: () -> Void
    @Environment(\.displayScale) private var displayScale
    @State private var draft: Draft
    @State private var copied = Toast()
    @State private var image = Loaded.waiting
    @State private var captured = ""
    @State private var length = ""
    @State private var showsText = false
    @State private var isLeaving = false
    @State private var failure: String?
    @State private var size: CGSize

    init(
        library: Library, entry: LibraryEntry, picture: LibraryEntry.Picture, tag: String?, close: @escaping () -> Void,
        pick: @escaping (String) -> Void, createNote: @escaping @MainActor (String) async throws -> Void,
        openEditor: @escaping () -> Void
    ) {
        self.library = library
        self.entry = entry
        self.picture = picture
        self.tag = tag
        self.close = close
        self.pick = pick
        self.createNote = createNote
        self.openEditor = openEditor
        _draft = State(initialValue: Draft(library: library, id: entry.id))
        _size = State(initialValue: Self.fitting(picture.aspect ?? 1.5))
    }

    static func isLong(_ aspect: Double) -> Bool {
        aspect < 0.4
    }

    static func size(showing aspect: Double, within limit: CGSize) -> CGSize {
        let room = CGSize(width: limit.width - side - inset * 2, height: limit.height - inset * 2)
        if isLong(aspect) {
            return CGSize(width: (min(room.width, column) + inset * 2 + side).rounded(), height: limit.height.rounded())
        }
        let shown = min(room.width, room.height * aspect)
        let stage = CGSize(width: max(shown, 300) + inset * 2, height: max(shown / aspect, 480) + inset * 2)
        return CGSize(width: (stage.width + side).rounded(), height: stage.height.rounded())
    }

    static func pixels(showing aspect: Double?, scale: CGFloat) -> Int {
        guard let aspect, isLong(aspect) else { return displaySide }
        return min(max(Int((column * scale / aspect).rounded(.up)), displaySide), longestSide)
    }

    var body: some View {
        HStack(spacing: 0) {
            stage
                .padding(Self.inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.well)
            details
                .frame(width: Self.side)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Palette.raised)
        }
        .frame(width: size.width, height: size.height)
        .task {
            if hasNotes {
                await draft.follow()
            }
        }
        .task {
            await load()
        }
        .onDisappear {
            Task { await draft.flush() }
        }
    }

    private var hasNotes: Bool {
        entry.kind == .screen
    }

    private var isLong: Bool {
        Self.isLong(picture.aspect ?? 1.5)
    }

    @ViewBuilder private var stage: some View {
        if showsText {
            capturedPage
        } else {
            switch image {
            case .waiting:
                Color.clear
            case .missing:
                ContentUnavailableView("Picture unavailable", systemImage: "photo")
            case .ready(let image) where isLong:
                ScrollView {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
                .framed()
            case .ready(let image):
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .framed()
            }
        }
    }

    private var capturedPage: some View {
        VStack(spacing: 0) {
            CapturedText(text: captured)
                .padding(.horizontal, 28)
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        stops: [.init(color: Palette.card.opacity(0), location: 0), .init(color: Palette.card, location: 0.7)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: 52)
                    .allowsHitTesting(false)
                }
            HStack(spacing: 8) {
                Text(failure ?? length)
                    .font(.system(size: 12))
                    .foregroundStyle(failure == nil ? Palette.gray : Color.red)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Button("Create note", systemImage: "square.and.pencil", action: makeNote)
                    .buttonStyle(.raised)
                    .disabled(isLeaving)
                    .help("Make a new note from this text")
            }
            .padding(EdgeInsets(top: 4, leading: 28, bottom: 14, trailing: 20))
        }
        .frame(maxWidth: CapturedText.column + 56)
        .surface(
            RoundedRectangle(cornerRadius: 10), fill: Palette.card, line: Palette.edge, shadow: Palette.float.opacity(0.6),
            radius: 12, y: 3
        )
        .clipShape(.rect(cornerRadius: 10))
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title)
                        .font(.system(size: 18, weight: .semibold))
                        .kerning(-0.3)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(entry.from)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.gray)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                CloseButton(action: close)
                    .offset(y: -3)
            }
            if !entry.topics.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    TagChips(tags: entry.topics, picked: tag, pick: pick)
                        .padding(.horizontal, Self.inset)
                }
                .padding(.horizontal, -Self.inset)
                .padding(.top, 16)
            }
            if !captured.isEmpty {
                IconSwitch(options: [(false, "photo", "Screenshot"), (true, "text.alignleft", "Captured text")], selection: $showsText)
                    .padding(.top, 16)
            }
            if hasNotes {
                notes
            } else {
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if let link = entry.item.link {
                    Button("Copy link", systemImage: copied.isShown ? "checkmark" : "link") {
                        Clipboard.copy(link.absoluteString)
                        copied.show("Link copied")
                    }
                    .buttonStyle(.quiet)
                    .contentTransition(.symbolEffect(.replace))
                    .padding(.leading, -9)
                }
                Spacer(minLength: 0)
                if hasNotes {
                    Button("Open in editor", systemImage: "arrow.up.left.and.arrow.down.right", action: leaveForEditor)
                        .buttonStyle(.raised)
                        .disabled(!canEdit)
                        .help("Write these notes in the full editor")
                }
            }
            .padding(.top, 16)
        }
        .padding(Self.inset)
    }

    @ViewBuilder private var notes: some View {
        Rectangle()
            .fill(Palette.line)
            .frame(height: 1)
            .padding(.vertical, 24)
        Text("Notes")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.gray)
        TextEditor(text: Bindable(draft).body)
            .font(.system(size: 14))
            .lineSpacing(5)
            .foregroundStyle(Palette.body)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .disabled(!canEdit)
            .accessibilityLabel("Notes")
            .padding(.horizontal, -5)
            .overlay(alignment: .topLeading) {
                if draft.body.isEmpty {
                    Text("Add a note")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.gray.opacity(0.6))
                        .allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
            .padding(.top, 8)
    }

    private var canEdit: Bool {
        draft.isLoaded && !isLeaving
    }

    private static func fitting(_ aspect: Double) -> CGSize {
        let window = NSApp.mainWindow
        guard let screen = (window?.screen ?? NSScreen.main)?.visibleFrame else {
            return CGSize(width: 1100, height: 640)
        }
        var width = min(screen.width * 0.9, 1720)
        var height = screen.height * 0.9
        if let frame = window?.frame {
            width = min(width, 2 * min(frame.midX - screen.minX, screen.maxX - frame.midX) - 24)
            height = min(height, 2 * min(frame.midY - screen.minY, screen.maxY - frame.midY) - 24)
        }
        return size(showing: aspect, within: CGSize(width: max(width, 900), height: max(height, 520)))
    }

    private func load() async {
        captured = ((try? await library.text(of: picture.file)) ?? [:]).sorted { $0.key < $1.key }.map(\.value)
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        length = "\(captured.split(whereSeparator: \.isWhitespace).count.formatted()) words"
        let side = Self.pixels(showing: picture.aspect, scale: displayScale)
        image = (try? await library.thumbnail(of: picture.file, maxSide: side)).map(Loaded.ready) ?? .missing
    }

    private func leaveForEditor() {
        guard !isLeaving else { return }
        isLeaving = true
        Task {
            await draft.flush()
            openEditor()
        }
    }

    private func makeNote() {
        guard !isLeaving else { return }
        isLeaving = true
        failure = nil
        Task {
            do {
                try await createNote(captured)
            } catch {
                failure = "The note could not be created. \(error.localizedDescription)"
                isLeaving = false
            }
        }
    }
}

private extension View {
    func framed() -> some View {
        clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge))
            .shadow(color: Palette.float.opacity(0.6), radius: 12, y: 3)
    }
}

struct CapturedText: NSViewRepresentable {
    static let column: CGFloat = 560

    final class Page: NSTextView {
        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            textContainer?.size.width = min(size.width, CapturedText.column)
        }
    }

    final class Coordinator {
        var shown: String?
    }

    let text: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let page = Page(usingTextLayoutManager: false)
        page.isEditable = false
        page.isSelectable = true
        page.isRichText = false
        page.drawsBackground = false
        page.textContainerInset = NSSize(width: 0, height: 24)
        page.textContainer?.lineFragmentPadding = 0
        page.textContainer?.widthTracksTextView = false
        page.textContainer?.size = NSSize(width: Self.column, height: .greatestFiniteMagnitude)
        page.layoutManager?.allowsNonContiguousLayout = false
        page.isVerticallyResizable = true
        page.isHorizontallyResizable = false
        page.autoresizingMask = [.width]
        page.minSize = .zero
        page.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        let scroll = NSScrollView()
        scroll.documentView = page
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard context.coordinator.shown != text, let page = scroll.documentView as? Page else { return }
        context.coordinator.shown = text
        let spacing = NSMutableParagraphStyle()
        spacing.lineSpacing = 7
        page.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 15),
            .foregroundColor: Palette.bodyColor,
            .paragraphStyle: spacing,
        ]))
        page.scroll(.zero)
    }
}
