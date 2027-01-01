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
        createNote: @escaping @MainActor (FileID) async throws -> Void
    ) {
        self.activeTag = activeTag
        self.pick = pick
        self.delete = delete
        _session = State(initialValue: CaptureSession(
            library: library, prepared: prepared, createNote: createNote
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
        .overlay(alignment: .bottomTrailing) {
            OptionsPanel(session, toast: toast)
                .frame(maxWidth: .infinity, alignment: .trailing)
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
                Button(action: openStage) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: PreparedCapture.isLong(entry.picture?.aspect ?? 1.5) ? nil : 400)
                        .clipShape(.rect(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(prepared.opened == nil ? "Open image" : "Open file")
            } else if prepared.opened != nil {
                Button(action: openStage) {
                    ContentUnavailableView("Tap to open", systemImage: "doc")
                        .frame(height: 220)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open file")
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

    private func openStage() {
        if prepared.opened != nil {
            isFileOpen = true
        } else {
            isZoomed = true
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
            if isReading {
                CreateNoteButton(session)
            }
            Spacer(minLength: 0)
            OptionsButton(session, in: .sheet)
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

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            ZoomingImage(image: image)
                .ignoresSafeArea()
                .accessibilityLabel("Image")
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.black.opacity(0.62), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.28)))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .padding(EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 12))
        }
        .statusBarHidden()
    }
}

private struct ZoomingImage: UIViewRepresentable {
    let image: CGImage

    func makeUIView(context: Context) -> ZoomingImageView { ZoomingImageView(image) }

    func updateUIView(_ view: ZoomingImageView, context: Context) {}
}

final class ZoomingImageView: UIScrollView, UIScrollViewDelegate {
    private static let closest: CGFloat = 5
    private static let doubleTap: CGFloat = 2.5
    private let picture: UIImageView
    private var laidOut = CGSize.zero

    init(_ image: CGImage) {
        picture = UIImageView(image: UIImage(cgImage: image))
        super.init(frame: .zero)
        delegate = self
        maximumZoomScale = Self.closest
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        picture.contentMode = .scaleAspectFill
        picture.accessibilityIgnoresInvertColors = true
        addSubview(picture)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if laidOut != bounds.size, bounds.width > 0, let image = picture.image {
            laidOut = bounds.size
            setZoomScale(1, animated: false)
            let size = CGSize(width: bounds.width, height: bounds.width * image.size.height / max(1, image.size.width))
            picture.frame = CGRect(origin: .zero, size: size)
            contentSize = size
            contentOffset = .zero
        }
        center()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

    private func center() {
        picture.center = CGPoint(
            x: max(contentSize.width, bounds.width) / 2, y: max(contentSize.height, bounds.height) / 2
        )
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard zoomScale <= 1.01 else {
            setZoomScale(1, animated: true)
            return
        }
        let point = tap.location(in: picture)
        let size = CGSize(width: bounds.width / Self.doubleTap, height: bounds.height / Self.doubleTap)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}
