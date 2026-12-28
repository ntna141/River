import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

struct CaptureSheet: View {
    private static let footerBottom: CGFloat = 16

    let activeTag: String?
    let pick: (String) -> Void
    let delete: (Item.ID) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(Toast.self) private var toast
    @State private var session: CaptureSession
    @State private var isZoomed = false
    @State private var isFileOpen = false
    @FocusState private var focus: CaptureField?

    init(
        library: Library,
        prepared: PreparedCapture,
        activeTag: String?,
        pick: @escaping (String) -> Void,
        delete: @escaping (Item.ID) async -> Bool,
        createNote: @escaping @MainActor (FileID) async throws -> Void,
        openEditor: @escaping @MainActor () async -> Bool
    ) {
        self.activeTag = activeTag
        self.pick = pick
        self.delete = delete
        _session = State(initialValue: CaptureSession(
            library: library, prepared: prepared, createNote: createNote, openEditor: openEditor
        ))
    }

    private var prepared: PreparedCapture { session.prepared }
    private var entry: LibraryEntry { session.entry }

    private var isReading: Bool {
        session.showsText && !prepared.captured.isEmpty
    }

    private var hasStage: Bool {
        prepared.image != nil || entry.kind != .link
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
        .overlay { OptionsDismissArea(session) }
        .overlay(alignment: .bottomLeading) {
            OptionsPanel(session, toast: toast, edge: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .confirming(toast)
                .padding(.horizontal, 20)
                .padding(.bottom, Self.footerBottom + Control.height)
        }
        .deleteQuestion(session, delete: delete)
        .fullScreenCover(isPresented: $isZoomed) {
            if let image = prepared.image {
                ZoomableImageViewer(image: image)
            }
        }
        .fullScreenCover(isPresented: $isFileOpen) {
            if let opened = prepared.opened {
                FileViewer(file: opened, title: entry.title, match: entry.match)
            }
        }
        .task {
            await session.note.follow()
        }
    }

    private var header: some View {
        ZStack(alignment: .leading) {
            if prepared.canToggle {
                CaptureModePicker(showsText: $session.showsText)
                    .frame(maxWidth: .infinity)
            } else if session.showsText {
                Button("Details", systemImage: "chevron.left") {
                    session.showsText = false
                }
                .buttonStyle(.soft)
            } else if prepared.linkPreview == nil && !prepared.captured.isEmpty {
                Button("Open reader", systemImage: "text.alignleft") {
                    session.showsText = true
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
            if let image = prepared.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: PreparedCapture.isLong(entry.picture?.aspect ?? 1.5) ? nil : 400)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge))
                    .onTapGesture {
                        if prepared.opened != nil {
                            isFileOpen = true
                        } else {
                            isZoomed = true
                        }
                    }
            } else {
                CaptureMissing(prepared)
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
            CaptureTitle(session, focus: $focus)

            EntryTrail(entry, showsLink: false)
                .padding(.top, 8)

            ItemFacts(
                library: session.library, entry: entry, tags: session.note.tags, picked: activeTag,
                isAddingTag: $session.isAddingTag, pick: pick
            )
                .padding(.top, 14)

            if let linkPreview = prepared.linkPreview {
                Rectangle()
                    .fill(Palette.line)
                    .frame(height: 1)
                    .padding(.top, 9)
                CapturedTextPreview(text: linkPreview) {
                    session.showsText = true
                }
                .padding(.top, 14)
            }

            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
                .padding(.top, prepared.linkPreview == nil ? 20 : 12)
                .padding(.bottom, 20)
            CaptureNotes(session, focus: $focus)
                .frame(minHeight: 140)
        }
        .padding(20)
        .background(Palette.raised)
    }

    private var capturedPage: some View {
        CapturedPage(session, margin: 20) {
            Color.clear
                .frame(height: 14)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            OptionsButton(session, in: .sheet)
            if isReading {
                CreateNoteButton(session)
            } else {
                Spacer(minLength: 12)
                if let opened = prepared.opened {
                    let page = opened.isPDF ? entry.match?.page : nil
                    Button(page.map { "Open page \($0 + 1)" } ?? "Open file", systemImage: "doc") { isFileOpen = true }
                }
                EditorButton(session)
            }
        }
        .buttonStyle(.soft)
        .padding(EdgeInsets(top: 12, leading: 20, bottom: Self.footerBottom, trailing: 20))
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
