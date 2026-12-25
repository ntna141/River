import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

struct CaptureSheet: View {
    let library: Library
    let entry: LibraryEntry
    let file: FileID?
    let activeTag: String?
    let pick: (String) -> Void
    let createNote: @MainActor (FileID) async throws -> Void
    let openEditor: @MainActor () async -> Void

    private let image: CGImage?
    private let captured: [NoteBlock]
    private let files: [String: FileInfo]
    private let capturedText: String
    private let opened: OpenedFile?
    private let linkPreview: AttributedString?

    @Environment(\.dismiss) private var dismiss
    @State private var draft: Draft
    @State private var showsText = false
    @State private var isAddingTag = false
    @State private var isLeaving = false
    @State private var isZoomed = false
    @State private var isFileOpen = false
    @State private var failure: String?

    init(
        library: Library,
        prepared: PreparedCapture,
        activeTag: String?,
        pick: @escaping (String) -> Void,
        createNote: @escaping @MainActor (FileID) async throws -> Void,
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
        linkPreview = prepared.linkPreview
        self.activeTag = activeTag
        self.pick = pick
        self.createNote = createNote
        self.openEditor = openEditor
        _draft = State(initialValue: Draft(
            library: library, id: prepared.entry.id, initial: prepared.initial, isGone: prepared.isGone
        ))
    }

    private var canEdit: Bool {
        draft.isLoaded && !isLeaving
    }

    private var isReading: Bool {
        showsText && !captured.isEmpty
    }

    private var hasStage: Bool {
        image != nil || entry.kind != .link
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if isReading {
                capturedPage
                    .padding(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if hasStage { stage }
                        details
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            footer
        }
        .background((isReading ? Palette.well : Palette.raised).ignoresSafeArea())
        .fullScreenCover(isPresented: $isZoomed) {
            if let image {
                ZoomableImageViewer(image: image)
            }
        }
        .fullScreenCover(isPresented: $isFileOpen) {
            if let opened {
                FileViewer(file: opened, title: entry.title, match: entry.match)
            }
        }
        .task {
            await draft.follow()
        }
    }

    private var header: some View {
        ZStack(alignment: .leading) {
            if image != nil && !captured.isEmpty {
                CaptureModePicker(showsText: $showsText)
                    .frame(maxWidth: .infinity)
            } else if showsText {
                Button("Details", systemImage: "chevron.left") {
                    showsText = false
                }
                .buttonStyle(.soft)
            } else if linkPreview == nil && !captured.isEmpty {
                Button("Open reader", systemImage: "text.alignleft") {
                    showsText = true
                }
                .buttonStyle(.soft)
            }
            Button("Close", systemImage: "xmark") { dismiss() }
                .buttonStyle(.icon(isFilled: false, size: 44))
                .frame(width: Control.height, height: Control.height)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(EdgeInsets(top: 16, leading: 20, bottom: 12, trailing: 20))
        .background(isReading || hasStage ? Palette.well : Palette.raised)
        .overlay(alignment: .bottom) {
            if !isReading && !hasStage {
                Rectangle()
                    .fill(Palette.line)
                    .frame(height: 1)
            }
        }
    }

    private var stage: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: PreparedCapture.isLong(entry.picture?.aspect ?? 1.5) ? nil : 400)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge))
                    .onTapGesture {
                        if opened != nil {
                            isFileOpen = true
                        } else {
                            isZoomed = true
                        }
                    }
            } else {
                ContentUnavailableView(
                    entry.kind == .file ? entry.title : "Picture unavailable", systemImage: entry.kind == .file ? "doc" : "photo"
                )
                    .frame(height: 220)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Palette.well)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleField
                .font(.system(size: 18, weight: .semibold))
                .kerning(-0.3)

            HStack(spacing: 8) {
                if let app = entry.app {
                    SourceApp(name: app, link: entry.link)
                }
                Text(entry.day)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.gray)
                    .lineLimit(1)
            }
            .padding(.top, 8)

            ItemFacts(library: library, entry: entry, picked: activeTag, isAddingTag: $isAddingTag, pick: pick)
                .padding(.top, 14)

            if let linkPreview {
                Rectangle()
                    .fill(Palette.line)
                    .frame(height: 1)
                    .padding(.top, 9)
                CapturedTextPreview(text: linkPreview) {
                    showsText = true
                }
                .padding(.top, 14)
            }

            notesSection
        }
        .padding(20)
        .background(Palette.raised)
    }

    @ViewBuilder private var titleField: some View {
        if draft.isLoaded && !draft.isGone {
            TextField("Title", text: titleText, prompt: Text(entry.title).foregroundStyle(Palette.gray), axis: .vertical)
                .plainTextInput(autocorrection: true)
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

    @ViewBuilder private var notesSection: some View {
        Rectangle()
            .fill(Palette.line)
            .frame(height: 1)
            .padding(.top, linkPreview == nil ? 20 : 12)
            .padding(.bottom, 20)
        Text("Notes")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.gray)
        TextEditor(text: Bindable(draft).body)
            .font(.system(size: 14))
            .lineSpacing(5)
            .foregroundStyle(Palette.body)
            .scrollContentBackground(.hidden)
            .disabled(!canEdit)
            .frame(minHeight: 120)
            .padding(.horizontal, -5)
            .overlay(alignment: .topLeading) {
                if draft.body.isEmpty {
                    Text("Add a note")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.gray.opacity(0.6))
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
            .padding(.top, 6)
    }

    private var capturedPage: some View {
        VStack(spacing: 0) {
            CapturedNote(library: library, blocks: captured, files: files)
                .padding(.horizontal, 20)
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        stops: [.init(color: Palette.card.opacity(0), location: 0), .init(color: Palette.card, location: 0.7)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: 52)
                    .allowsHitTesting(false)
                }
            CopyButton(text: capturedText, help: "Copy text")
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(EdgeInsets(top: 4, leading: 20, bottom: 14, trailing: 16))
        }
        .surface(
            RoundedRectangle(cornerRadius: 10), fill: Palette.card, line: Palette.edge, shadow: Palette.float.opacity(0.6),
            radius: 12, y: 3
        )
        .clipShape(.rect(cornerRadius: 10))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if isReading, let failure {
                Text(failure)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.danger)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            if isReading {
                Button("Create note", systemImage: "square.and.pencil", action: makeNote)
                    .disabled(isLeaving)
            } else {
                if opened != nil {
                    Button(entry.match.map { "Open page \($0.page + 1)" } ?? "Open file", systemImage: "doc") { isFileOpen = true }
                }
                Button("Open in editor", systemImage: "arrow.up.left.and.arrow.down.right", action: leaveForEditor)
                    .disabled(!canEdit)
            }
        }
        .buttonStyle(.soft)
        .padding(EdgeInsets(top: 12, leading: 20, bottom: 16, trailing: 20))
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

private struct FileViewer: View {
    let file: OpenedFile
    let title: String
    let match: FileMatch?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 12)
                ShareLink(item: file.url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.icon(isFilled: false, size: 44))
                Button("Close", systemImage: "xmark") { dismiss() }
                    .buttonStyle(.icon(isFilled: false, size: 44))
            }
            .padding(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 8))
            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
            FileView(file: file, match: match)
                .ignoresSafeArea(edges: .bottom)
        }
        .background(Palette.well.ignoresSafeArea())
    }
}

private struct ZoomableImageViewer: View {
    let image: CGImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            ScrollView([.horizontal, .vertical], showsIndicators: false) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .containerRelativeFrame(.horizontal)
                    .scaleEffect(scale)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                scale = min(max(lastScale * value.magnification, 1), 5)
                            }
                            .onEnded { _ in
                                lastScale = scale
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            scale = scale > 1 ? 1 : 2.5
                            lastScale = scale
                        }
                    }
            }
            CloseButton(action: { dismiss() })
                .padding(18)
        }
    }
}
