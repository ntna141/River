import AppKit
import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

struct CaptureSheet: View {
    private enum Focus: Hashable {
        case sheet, title, notes
    }

    private static let side: CGFloat = 320
    private static let inset: CGFloat = 28
    private static let gap: CGFloat = 14
    private static let footerHeight = Control.height + gap * 2

    let library: Library
    let entry: LibraryEntry
    let file: FileID?
    let tag: String?
    let close: () -> Void
    let pick: (String) -> Void
    let createNote: @MainActor (FileID) async throws -> Void
    let openEditor: @MainActor () async -> Void
    private let hasStage: Bool
    private let image: CGImage?
    private let captured: [NoteBlock]
    private let files: [String: FileInfo]
    private let capturedText: String
    private let opened: OpenedFile?
    @State private var draft: Draft
    @State private var showsText = false
    @State private var isLeaving = false
    @State private var failure: String?
    @State private var size: CGSize
    @State private var isAddingTag = false
    @FocusState private var focus: Focus?

    init(
        library: Library, prepared: PreparedCapture, tag: String?, close: @escaping () -> Void,
        pick: @escaping (String) -> Void, createNote: @escaping @MainActor (FileID) async throws -> Void,
        openEditor: @escaping @MainActor () async -> Void
    ) {
        self.library = library
        entry = prepared.entry
        file = prepared.file
        image = prepared.image
        captured = prepared.captured
        files = prepared.files
        capturedText = prepared.capturedText
        opened = prepared.opened
        self.tag = tag
        self.close = close
        self.pick = pick
        self.createNote = createNote
        self.openEditor = openEditor
        _draft = State(initialValue: Draft(
            library: library, id: prepared.entry.id, initial: prepared.initial, isGone: prepared.isGone
        ))
        hasStage = prepared.entry.kind != .link || prepared.image != nil || !prepared.captured.isEmpty
        if hasStage {
            let margin = Self.margin(hasToggle: prepared.image != nil && !prepared.captured.isEmpty)
            _size = State(initialValue: Self.fitting(prepared.entry.picture?.aspect ?? Self.usualAspect(of: prepared.entry), margin: margin))
        } else {
            _size = State(initialValue: CGSize(width: Self.side, height: 520))
        }
    }

    private static func usualAspect(of entry: LibraryEntry) -> Double {
        entry.kind == .file ? 0.77 : 1.5
    }

    private static func margin(hasToggle: Bool) -> CGFloat {
        hasToggle ? footerHeight : inset
    }

    static func size(showing aspect: Double, within limit: CGSize, margin: CGFloat) -> CGSize {
        let room = CGSize(width: limit.width - side - margin * 2, height: limit.height - margin * 2)
        if PreparedCapture.isLong(aspect) {
            return CGSize(width: (min(room.width, PreparedCapture.column) + margin * 2 + side).rounded(), height: limit.height.rounded())
        }
        let shown = min(room.width, room.height * aspect)
        let stage = CGSize(width: max(shown, 300) + margin * 2, height: max(shown / aspect, 480) + margin * 2)
        return CGSize(width: (stage.width + side).rounded(), height: stage.height.rounded())
    }

    var body: some View {
        HStack(spacing: 0) {
            if hasStage {
                stage
                    .padding(Self.margin(hasToggle: canToggle))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.well)
                    .overlay(alignment: .bottom) {
                        if canToggle {
                            CaptureModePicker(showsText: $showsText)
                                .frame(height: Self.footerHeight)
                        }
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
        .onChange(of: isAddingTag) { _, adding in
            if adding {
                focus = nil
            }
        }
        .background(EscapeKey(isEnabled: !isAddingTag, action: close))
        .task {
            await draft.follow()
        }
    }

    private var canToggle: Bool {
        image != nil && !captured.isEmpty
    }

    private var isLong: Bool {
        PreparedCapture.isLong(entry.picture?.aspect ?? 1.5)
    }

    @ViewBuilder private var stage: some View {
        if let opened {
            FileView(file: opened, match: entry.match)
                .framed()
        } else if showsText || (image == nil && !captured.isEmpty) {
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
            ContentUnavailableView(
                entry.kind == .file ? "File unavailable" : "Picture unavailable", systemImage: entry.kind == .file ? "doc" : "photo"
            )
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
                    .disabled(isLeaving || file == nil)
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
                CloseButton(action: close, isEscapeOn: !isAddingTag, isFilled: false)
                    .offset(y: -3)
            }
            facts
            notes
            HStack(spacing: 8) {
                if let opened {
                    Button("Open file", systemImage: "arrow.up.forward.app") { NSWorkspace.shared.open(opened.url) }
                        .buttonStyle(.soft)
                        .help("Open a copy in its own app")
                }
                Button("Open in editor", systemImage: "arrow.up.left.and.arrow.down.right", action: leaveForEditor)
                    .buttonStyle(.soft)
                    .disabled(!canEdit)
                    .help("Write these notes in the full editor")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.top, 16)
        }
        .padding([.top, .horizontal], Self.inset)
        .padding(.bottom, canToggle ? Self.gap : Self.inset)
    }

    @ViewBuilder private var title: some View {
        if draft.isLoaded && !draft.isGone {
            TextField("Title", text: titleText, prompt: Text(entry.title).foregroundStyle(Palette.gray), axis: .vertical)
                .plainTextInput(autocorrection: true)
                .focused($focus, equals: .title)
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
        guard let file, !isLeaving else { return }
        isLeaving = true
        failure = nil
        Task {
            do {
                try await createNote(file)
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
