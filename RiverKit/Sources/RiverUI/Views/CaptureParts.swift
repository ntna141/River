import RiverDesign
import RiverLibrary
public import SwiftUI

public enum CaptureField: Hashable {
    case sheet, title, notes
}

public struct CaptureTitle: View {
    private let session: CaptureSession
    private let focus: FocusState<CaptureField?>.Binding

    public init(_ session: CaptureSession, focus: FocusState<CaptureField?>.Binding) {
        self.session = session
        self.focus = focus
    }

    public var body: some View {
        Group {
            if session.draft.isLoaded && !session.draft.isGone {
                TextField("Title", text: title, prompt: Text(session.entry.title).foregroundStyle(Palette.gray), axis: .vertical)
                    .plainTextInput(autocorrection: true)
                    .focused(focus, equals: .title)
                    .lineLimit(1...3)
                    .disabled(!session.canEdit)
                    .accessibilityLabel("Title")
            } else {
                Text(session.entry.title)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 18, weight: .semibold))
        .kerning(-0.3)
    }

    private var title: Binding<String> {
        Binding {
            session.draft.title
        } set: {
            session.draft.title = $0.replacing(/\s*\n\s*/, with: " ")
        }
    }
}

public struct CaptureNotes: View {
    #if os(macOS)
    private static let inset: CGFloat = 0
    #else
    private static let inset: CGFloat = 8
    #endif

    private let session: CaptureSession
    private let focus: FocusState<CaptureField?>.Binding

    public init(_ session: CaptureSession, focus: FocusState<CaptureField?>.Binding) {
        self.session = session
        self.focus = focus
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.gray)
            TextEditor(text: Bindable(session.draft).body)
                .font(.system(size: 14))
                .lineSpacing(5)
                .foregroundStyle(Palette.body)
                .focused(focus, equals: .notes)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .disabled(!session.canEdit)
                .accessibilityLabel("Notes")
                .padding(.horizontal, -5)
                .overlay(alignment: .topLeading) {
                    if session.draft.body.isEmpty {
                        Text("Add a note")
                            .font(.system(size: 14))
                            .foregroundStyle(Palette.gray.opacity(0.6))
                            .padding(.top, Self.inset)
                            .allowsHitTesting(false)
                    }
                }
        }
    }
}

public struct CaptureMissing: View {
    private let prepared: PreparedCapture

    public init(_ prepared: PreparedCapture) {
        self.prepared = prepared
    }

    public var body: some View {
        if prepared.entry.kind == .file {
            ContentUnavailableView(prepared.opened == nil ? "File unavailable" : "No preview", systemImage: "doc")
        } else {
            ContentUnavailableView("Picture unavailable", systemImage: "photo")
        }
    }
}

public struct CapturedPage<Footer: View>: View {
    private let session: CaptureSession
    private let margin: CGFloat
    private let footer: Footer

    public init(_ session: CaptureSession, margin: CGFloat, @ViewBuilder footer: () -> Footer) {
        self.session = session
        self.margin = margin
        self.footer = footer()
    }

    public var body: some View {
        VStack(spacing: 0) {
            CapturedNote(library: session.library, blocks: session.prepared.captured, files: session.prepared.files)
                .padding(.horizontal, margin)
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        stops: [.init(color: Palette.card.opacity(0), location: 0), .init(color: Palette.card, location: 0.7)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: 52)
                    .allowsHitTesting(false)
                }
            footer
        }
        .surface(
            RoundedRectangle(cornerRadius: 10), fill: Palette.card, line: Palette.edge, shadow: Palette.float.opacity(0.6),
            radius: 12, y: 3
        )
        .clipShape(.rect(cornerRadius: 10))
    }
}

public struct CreateNoteButton: View {
    private let session: CaptureSession

    public init(_ session: CaptureSession) {
        self.session = session
    }

    public var body: some View {
        if let failure = session.failure {
            Text(failure)
                .font(.system(size: 12))
                .foregroundStyle(Palette.danger)
                .lineLimit(1)
        }
        Spacer(minLength: 12)
        Button("Create note", systemImage: "square.and.pencil", action: session.makeNote)
            .buttonStyle(.soft)
            .disabled(!session.canMakeNote)
            .help("Make a new note from this text")
    }
}

public struct EditorButton: View {
    private let session: CaptureSession

    public init(_ session: CaptureSession) {
        self.session = session
    }

    public var body: some View {
        Button("Open in editor", systemImage: "arrow.up.left.and.arrow.down.right", action: session.leaveForEditor)
            .buttonStyle(.soft)
            .disabled(!session.canEdit)
            .help("Write these notes in the full editor")
    }
}

public struct ShareFileButton: View {
    private let file: OpenedFile

    public init(_ file: OpenedFile) {
        self.file = file
    }

    public var body: some View {
        ShareLink(item: file.url) {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        .help("Share this file")
    }
}
