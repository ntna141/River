import AppKit
import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

struct CaptureSheet: View {
    private static let side: CGFloat = 320
    private static let inset: CGFloat = 28
    private static let gap: CGFloat = 14
    private static let room = side - inset * 2
    private static let footerHeight = Control.height + gap * 2

    let tag: String?
    let close: () -> Void
    let pick: (String) -> Void
    let delete: (Item.ID) async -> Bool
    private let session: CaptureSession
    private let hasStage: Bool
    @Environment(Toast.self) private var toast
    @Environment(CaptureTour.self) private var tour
    @State private var size: CGSize
    @State private var hasWritten: Bool
    @FocusState private var focus: CaptureField?

    init(
        _ session: CaptureSession, tag: String?, close: @escaping () -> Void,
        pick: @escaping (String) -> Void, delete: @escaping (Item.ID) async -> Bool
    ) {
        let prepared = session.prepared
        self.session = session
        self.tag = tag
        self.close = close
        self.pick = pick
        self.delete = delete
        _hasWritten = State(initialValue: Self.hasWords(session.draft.body))
        hasStage = prepared.entry.kind != .link || prepared.image != nil || !prepared.captured.isEmpty
        if hasStage {
            let margin = Self.margin(hasToggle: prepared.canToggle)
            _size = State(initialValue: Self.fitting(prepared.entry.picture?.aspect ?? Self.usualAspect(of: prepared.entry), margin: margin))
        } else {
            _size = State(initialValue: CGSize(width: Self.side, height: 520))
        }
    }

    private var prepared: PreparedCapture { session.prepared }
    private var entry: LibraryEntry { session.entry }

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
                    .padding(Self.margin(hasToggle: prepared.canToggle))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.well)
                    .overlay(alignment: .bottom) {
                        if prepared.canToggle {
                            CaptureModePicker(showsText: Bindable(session).showsText)
                                .frame(height: Self.footerHeight)
                        }
                    }
                    .disabled(isOnTour && !tour.hasSeenEditor)
            }
            details
                .frame(width: Self.side)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Palette.raised)
        }
        .frame(width: size.width, height: size.height)
        .overlay { OptionsDismissArea(session) }
        .overlay(alignment: .bottomTrailing) {
            OptionsPanel(session, toast: toast, edge: .leading)
                .frame(width: Self.room, alignment: .leading)
                .confirming(toast)
                .padding(.bottom, bottomPadding + Control.height)
                .padding(.trailing, Self.inset)
        }
        .overlayPreferenceValue(CaptureControlKey.self) { controls in
            if isOnTour {
                CaptureTourRing(tour: tour, controls: controls, hasNotes: hasWritten, showsText: session.showsText)
            }
        }
        .deleteQuestion(session, delete: delete)
        .background {
            Color.clear
                .focusable()
                .focusEffectDisabled()
                .focused($focus, equals: .sheet)
        }
        .defaultFocus($focus, .sheet)
        .onChange(of: session.isAddingTag) { _, adding in
            if adding {
                focus = nil
            }
        }
        .background(EscapeKey(isEnabled: !session.isAddingTag) {
            if session.isUsingOptions {
                session.closeOptions()
            } else {
                close()
            }
        })
        .task {
            await session.follow()
        }
        .task(id: session.draft.body) {
            guard Self.hasWords(session.draft.body) else {
                hasWritten = false
                return
            }
            guard !hasWritten else { return }
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled {
                hasWritten = true
            }
        }
        .onAppear {
            if isOnTour, !tour.hasSeenEditor, !hasWritten {
                focus = .notes
            }
        }
    }

    private static func hasWords(_ text: String) -> Bool { !text.allSatisfy(\.isWhitespace) }

    private var isOnTour: Bool { tour.leads(to: entry.id) }

    private var isLong: Bool {
        PreparedCapture.isLong(entry.picture?.aspect ?? 1.5)
    }

    @ViewBuilder private var stage: some View {
        if session.showsText || (prepared.image == nil && !prepared.captured.isEmpty) {
            capturedPage
        } else if let image = prepared.image {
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
            CaptureMissing(prepared)
        }
    }

    private var capturedPage: some View {
        CapturedPage(session, margin: 28) {
            HStack(spacing: 8) {
                CreateNoteButton(session)
            }
            .padding(EdgeInsets(top: 4, leading: 28, bottom: 14, trailing: 20))
        }
        .frame(maxWidth: CapturedNote.column + 56)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    CaptureTitle(session, focus: $focus)
                    EntryTrail(entry, showsLink: false)
                        .padding(.top, 4)
                }
                Spacer(minLength: 0)
                CloseButton(action: close, isEscapeOn: !session.isAddingTag && !session.isUsingOptions, isFilled: false)
                    .offset(y: -3)
            }
            ItemFacts(
                library: session.library, entry: entry, tags: session.note.tags, picked: tag,
                isAddingTag: Bindable(session).isAddingTag, pick: pick
            )
                .padding(.top, 14)
            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
                .padding(.vertical, 24)
            CaptureNotes(session, focus: $focus)
                .frame(maxHeight: .infinity)
            HStack(spacing: 8) {
                OptionsButton(session, in: .sheet)
                    .disabled(isOnTour)
                Spacer(minLength: 0)
                EditorButton(session)
                    .disabled(isOnTour && !hasWritten)
            }
            .padding(.top, 16)
        }
        .padding([.top, .horizontal], Self.inset)
        .padding(.bottom, bottomPadding)
    }

    private var bottomPadding: CGFloat {
        prepared.canToggle ? Self.gap : Self.inset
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
}

private extension View {
    func framed() -> some View {
        clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge))
            .shadow(color: Palette.float.opacity(0.6), radius: 12, y: 3)
    }
}
