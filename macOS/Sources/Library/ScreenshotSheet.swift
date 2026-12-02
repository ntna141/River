import AppKit
import RiverCore
import RiverKit
import RiverMacKit
import SwiftUI

struct PreparedScreenshot {
    let entry: LibraryEntry
    let picture: LibraryEntry.Picture
    let image: CGImage?
    let captured: [NoteBlock]
    let files: [String: FileInfo]
    let capturedText: String
    let initial: (text: String, version: Data)?
    let isGone: Bool
}

struct ScreenshotSheet: View {
    private enum Focus: Hashable {
        case sheet, title, notes
    }

    private static let side: CGFloat = 320
    private static let inset: CGFloat = 28
    private static let gap: CGFloat = 14
    private static let column: CGFloat = 620
    private static let displaySide = 2800
    private static let longestSide = 8192

    let library: Library
    let entry: LibraryEntry
    let picture: LibraryEntry.Picture
    let tag: String?
    let close: () -> Void
    let pick: (String) -> Void
    let createNote: @MainActor () async throws -> Void
    let openEditor: @MainActor () async -> Void
    private let image: CGImage?
    private let captured: [NoteBlock]
    private let files: [String: FileInfo]
    private let capturedText: String
    @State private var draft: Draft
    @State private var showsText = false
    @State private var isLeaving = false
    @State private var failure: String?
    @State private var size: CGSize
    @State private var isAddingTag = false
    @FocusState private var focus: Focus?

    init(
        library: Library, prepared: PreparedScreenshot, tag: String?, close: @escaping () -> Void,
        pick: @escaping (String) -> Void, createNote: @escaping @MainActor () async throws -> Void,
        openEditor: @escaping @MainActor () async -> Void
    ) {
        self.library = library
        entry = prepared.entry
        picture = prepared.picture
        image = prepared.image
        captured = prepared.captured
        files = prepared.files
        capturedText = prepared.capturedText
        self.tag = tag
        self.close = close
        self.pick = pick
        self.createNote = createNote
        self.openEditor = openEditor
        _draft = State(initialValue: Draft(
            library: library, id: prepared.entry.id, initial: prepared.initial, isGone: prepared.isGone
        ))
        _size = State(initialValue: Self.fitting(prepared.picture.aspect ?? 1.5, margin: Self.margin(hasToggle: !prepared.captured.isEmpty)))
    }

    @MainActor
    static func prepare(
        entry: LibraryEntry, picture: LibraryEntry.Picture, scale: CGFloat, library: Library
    ) async -> PreparedScreenshot {
        let side = pixels(showing: picture.aspect, scale: scale)
        let entryID = entry.id
        let hasNotes = entry.kind == .screen
        async let loadedImage = try? await library.thumbnail(of: picture.file, maxSide: side)
        async let parsed = parse(entryID: entryID, picture: picture, library: library)
        async let loadedState = hasNotes ? (try? await library.state(of: entryID)) : nil
        let (image, text, state) = await (loadedImage, parsed, loadedState)
        return PreparedScreenshot(
            entry: entry, picture: picture, image: image, captured: text.captured, files: text.files,
            capturedText: text.plain, initial: state, isGone: hasNotes && state == nil
        )
    }

    @concurrent
    static func capturedText(
        for entryID: Item.ID, picture: LibraryEntry.Picture, library: Library
    ) async -> String {
        await parse(entryID: entryID, picture: picture, library: library).plain
    }

    @concurrent
    private static func parse(
        entryID: Item.ID, picture: LibraryEntry.Picture, library: Library
    ) async -> (captured: [NoteBlock], files: [String: FileInfo], plain: String) {
        let attached = (try? await library.files(of: entryID)) ?? []
        let files = Dictionary(attached.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let text = ((try? await library.text(of: picture.file)) ?? [:]).sorted { $0.key < $1.key }.map(\.value)
            .joined(separator: "\n")
        let shown = attached.first { $0.id == picture.file }.map { NotePicture.address(of: $0.name) }
        let captured = NoteBlock.blocks(of: Titled(text).body).filter { block in
            guard case .image(let file) = block.kind else { return true }
            return file != shown
        }
        let plain = captured.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        return (captured, files, plain)
    }

    static func isLong(_ aspect: Double) -> Bool {
        aspect < 0.4
    }

    private static func margin(hasToggle: Bool) -> CGFloat {
        hasToggle ? Control.height + gap * 2 : inset
    }

    static func size(showing aspect: Double, within limit: CGSize, margin: CGFloat) -> CGSize {
        let room = CGSize(width: limit.width - side - margin * 2, height: limit.height - margin * 2)
        if isLong(aspect) {
            return CGSize(width: (min(room.width, column) + margin * 2 + side).rounded(), height: limit.height.rounded())
        }
        let shown = min(room.width, room.height * aspect)
        let stage = CGSize(width: max(shown, 300) + margin * 2, height: max(shown / aspect, 480) + margin * 2)
        return CGSize(width: (stage.width + side).rounded(), height: stage.height.rounded())
    }

    static func pixels(showing aspect: Double?, scale: CGFloat) -> Int {
        guard let aspect, isLong(aspect) else { return displaySide }
        return min(max(Int((column * scale / aspect).rounded(.up)), displaySide), longestSide)
    }

    var body: some View {
        HStack(spacing: 0) {
            stage
                .padding(Self.margin(hasToggle: !captured.isEmpty))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.well)
                .overlay(alignment: .bottom) {
                    if !captured.isEmpty {
                        Button(
                            showsText ? "Screenshot" : "Captured text",
                            systemImage: showsText ? "photo" : "text.alignleft"
                        ) {
                            showsText.toggle()
                        }
                        .buttonStyle(.soft)
                        .help(showsText ? "Show the screenshot" : "Show the text captured with this screenshot")
                        .padding(Self.gap)
                    }
                }
            details
                .frame(width: Self.side)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Palette.raised)
        }
        .frame(width: size.width, height: size.height)
        .background {
            Color.clear
                .focusable()
                .focusEffectDisabled()
                .focused($focus, equals: .sheet)
        }
        .defaultFocus($focus, .sheet)
        .background(EscapeKey(isEnabled: !isAddingTag, action: close))
        .task {
            if hasNotes {
                await draft.follow()
            }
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
        } else if let image {
            if isLong {
                ScrollView {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
                .framed()
            } else {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .framed()
            }
        } else {
            ContentUnavailableView("Picture unavailable", systemImage: "photo")
        }
    }

    private var capturedPage: some View {
        VStack(spacing: 0) {
            CapturedNote(library: library, blocks: captured, files: files)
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
                if let failure {
                    Text(failure)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.red)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                Button("Create note", systemImage: "square.and.pencil", action: makeNote)
                    .buttonStyle(.soft)
                    .disabled(isLeaving)
                    .help("Make a new note from this text")
            }
            .padding(EdgeInsets(top: 4, leading: 28, bottom: 14, trailing: 20))
        }
        .overlay(alignment: .topTrailing) {
            CopyButton(text: capturedText, help: "Copy text")
                .background(Palette.card, in: Control.chip)
                .padding(12)
        }
        .frame(maxWidth: CapturedNote.column + 56)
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
                    title
                        .font(.system(size: 18, weight: .semibold))
                        .kerning(-0.3)
                    HStack(spacing: 8) {
                        if let app = entry.app {
                            SourceApp(name: app, bundleID: entry.appID, link: entry.link)
                        }
                        Text(entry.day)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.gray)
                            .lineLimit(1)
                    }
                    .padding(.top, 4)
                }
                Spacer(minLength: 0)
                CloseButton(action: close, isEscapeOn: !isAddingTag)
                    .offset(y: -3)
            }
            facts
            if hasNotes {
                notes
            } else {
                Spacer(minLength: 0)
            }
            if hasNotes {
                Button("Open in editor", systemImage: "arrow.up.left.and.arrow.down.right", action: leaveForEditor)
                    .buttonStyle(.soft)
                    .disabled(!canEdit)
                    .help("Write these notes in the full editor")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, 16)
            }
        }
        .padding(Self.inset)
    }

    @ViewBuilder private var title: some View {
        if hasNotes && draft.isLoaded && !draft.isGone {
            TextField("Title", text: titleText, prompt: Text(entry.title).foregroundStyle(Palette.gray), axis: .vertical)
                .textFieldStyle(.plain)
                .focused($focus, equals: .title)
                .focusEffectDisabled()
                .lineLimit(1...3)
                .disabled(!canEdit)
                .accessibilityLabel("Title")
        } else {
            Text(entry.title)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var titleText: Binding<String> {
        Binding {
            draft.title
        } set: {
            draft.title = $0.replacing(/\s*\n\s*/, with: " ")
        }
    }

    private var facts: some View {
        ItemFacts(library: library, entry: entry, picked: tag, isAddingTag: $isAddingTag, pick: pick)
            .padding(.top, 14)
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
            .focused($focus, equals: .notes)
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

    private static func fitting(_ aspect: Double, margin: CGFloat) -> CGSize {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        guard let screen = (window?.screen ?? NSScreen.main)?.visibleFrame else {
            return CGSize(width: 1100, height: 640)
        }
        var width = min(screen.width * 0.9, 1720)
        var height = screen.height * 0.9
        if let frame = window?.frame {
            width = min(width, 2 * min(frame.midX - screen.minX, screen.maxX - frame.midX) - 24)
            height = min(height, 2 * min(frame.midY - screen.minY, screen.maxY - frame.midY) - 24)
        }
        return size(showing: aspect, within: CGSize(width: max(width, 900), height: max(height, 520)), margin: margin)
    }

    private func leaveForEditor() {
        guard !isLeaving else { return }
        isLeaving = true
        Task {
            await draft.flush()
            await openEditor()
        }
    }

    private func makeNote() {
        guard !isLeaving else { return }
        isLeaving = true
        failure = nil
        Task {
            do {
                try await createNote()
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

struct CapturedNote: View {
    static let column: CGFloat = 560

    let library: Library
    let blocks: [NoteBlock]
    let files: [String: FileInfo]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                NoteBlockList(library: library, blocks: blocks, files: files)
            }
            .frame(maxWidth: Self.column, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        }
        .scrollIndicators(.automatic)
    }
}
