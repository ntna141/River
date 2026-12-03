import AppKit
import Observation
import RiverCore
import RiverHelperKit
import RiverKit
import SwiftUI

struct NotchGeometry: Equatable {
    let screenFrame: CGRect
    let notchWidth: CGFloat
    let notchHeight: CGFloat

    var sheetTop: CGFloat { notchHeight + Toolbar.gap }
    var expandedWidth: CGFloat {
        let row = LibraryGrid.Presentation.notchRow
        let width = row.edgeInset + row.cardSize.width * 2.5 + row.spacing * 2
        return min(width, screenFrame.width - 80)
    }
    var panelWidth: CGFloat { expandedWidth + 120 }
    var panelHeight: CGFloat { 600 }

    var panelRect: NSRect {
        NSRect(
            x: (screenFrame.midX - panelWidth / 2).rounded(),
            y: (screenFrame.maxY - panelHeight).rounded(),
            width: panelWidth.rounded(),
            height: panelHeight.rounded()
        )
    }

    static func forScreen(_ screen: NSScreen) -> NotchGeometry {
        let frame = screen.frame
        let safeTop = screen.safeAreaInsets.top
        if safeTop > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let width = max(frame.width - left.width - right.width, 160)
            return NotchGeometry(screenFrame: frame, notchWidth: width, notchHeight: safeTop)
        }
        let menuBar = max(frame.maxY - screen.visibleFrame.maxY, 24)
        return NotchGeometry(screenFrame: frame, notchWidth: 180, notchHeight: menuBar)
    }
}

@MainActor @Observable
final class NotchNoteSession {
    let id = UUID()
    let isNew: Bool
    let openedDirectly: Bool
    let draft: NotchDraft
    let controller = MarkdownEditor.Controller()
    var isEditorShown = false

    init(bridge: NotchBridge, openedDirectly: Bool) {
        isNew = true
        self.openedDirectly = openedDirectly
        draft = NotchDraft(bridge: bridge)
    }

    init(bridge: NotchBridge, entry: LibraryEntry) {
        isNew = false
        openedDirectly = false
        draft = NotchDraft(bridge: bridge, entry: entry)
    }
}

@MainActor @Observable
final class NotchScreenshotSession {
    let id = UUID()
    let entry: LibraryEntry
    var image: CGImage?
    var capturedText = ""
    var isLoaded = false
    var showsText = false

    init(entry: LibraryEntry) {
        self.entry = entry
    }
}

enum NotchMode {
    case search
    case note(NotchNoteSession)
    case screenshot(NotchScreenshotSession)

    var isSearch: Bool {
        if case .search = self { true } else { false }
    }

    var isNewNote: Bool {
        if case .note(let session) = self { session.isNew } else { false }
    }

    var isNote: Bool {
        if case .note = self { true } else { false }
    }
}

@MainActor @Observable
final class NotchState {
    var geometry: NotchGeometry
    var isExpanded = false
    var mode: NotchMode = .search
    var searchFocusToken = 0
    let toast = Toast()
    let stage = EditorStage()

    init(geometry: NotchGeometry) {
        self.geometry = geometry
    }
}

struct NotchRootView: View {
    let bridge: NotchBridge
    let state: NotchState
    let onStartNewNote: () -> Void
    let onOpenEntry: (LibraryEntry) -> Void
    let onBackToSearch: () -> Void
    let onOpenInRiver: () -> Void
    let onDismiss: () -> Void

    @State private var isDragging = false

    private enum Height {
        static let editor: CGFloat = 382
        static let trail: CGFloat = 36
        static let top: CGFloat = 10
        static let header: CGFloat = 22
        static let sectionGap: CGFloat = 6
        static let bottom: CGFloat = 12
        static let noMatches: CGFloat = 64
        static let emptyLibrary: CGFloat = 64
    }

    private let rowMetrics = LibraryGrid.Presentation.notchRow

    private var surfaceColor: Color {
        state.mode.isNote ? Palette.page : Palette.window
    }

    private var trailEntry: LibraryEntry? {
        switch state.mode {
        case .search:
            nil
        case .note(let session):
            session.draft.entry.flatMap { $0.app != nil || !session.isNew ? $0 : nil }
        case .screenshot(let session):
            session.entry
        }
    }

    private var matchesHeight: CGFloat {
        bridge.matches.isEmpty ? Height.noMatches : rowMetrics.height
    }

    private var similarHeight: CGFloat {
        bridge.similar.isEmpty ? 0 : rowMetrics.height
    }

    private var recentHeight: CGFloat {
        bridge.isLoaded && bridge.matches.isEmpty ? Height.emptyLibrary : rowMetrics.height
    }

    private var contentHeight: CGFloat {
        switch state.mode {
        case .search:
            let sections = if bridge.isSearchActive {
                matchesHeight + Height.sectionGap + Height.header + similarHeight
            } else {
                Height.header + recentHeight
            }
            return Height.top + sections + Height.bottom
        case .note, .screenshot:
            return Height.editor + (trailEntry == nil ? 0 : Height.trail)
        }
    }

    private var sheetWidth: CGFloat {
        state.isExpanded ? state.geometry.expandedWidth : state.geometry.notchWidth
    }

    private var sheetHeight: CGFloat {
        state.isExpanded ? contentHeight : state.geometry.notchHeight
    }

    var body: some View {
        ZStack(alignment: .top) {
            StageHost(stage: state.stage)
                .frame(width: state.geometry.expandedWidth, height: Height.editor)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .opacity(0)

            Color.clear
                .contentShape(.rect)
                .onTapGesture(perform: onDismiss)

            VStack(spacing: Toolbar.gap) {
                sheet
                if state.isExpanded {
                    floatingBottomBar
                        .frame(maxWidth: state.geometry.expandedWidth)
                        .onTapGesture {}
                        .transition(.opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.96, anchor: .top)))
                }
            }
            .padding(.top, state.isExpanded ? state.geometry.sheetTop : 0)
        }
        .frame(width: state.geometry.panelWidth, height: state.geometry.panelHeight, alignment: .top)
        .background(EscapeKey(isEnabled: state.isExpanded && !isDragging, action: handleEscape))
        .background {
            Button("New Note", action: onStartNewNote)
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!state.isExpanded || !state.mode.isSearch)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Focus Search") {
                if !state.mode.isSearch {
                    onBackToSearch()
                }
                focusSearch()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(!state.isExpanded)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.76), value: state.isExpanded)
        .animation(.spring(response: 0.3, dampingFraction: 0.88), value: contentHeight)
    }

    private var sheet: some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(.rect)
                .onTapGesture {}

            if state.isExpanded {
                VStack(spacing: 0) {
                    if let trailEntry {
                        trail(of: trailEntry)
                    }
                    content
                }
                .frame(width: state.geometry.expandedWidth, height: contentHeight, alignment: .top)
                .transition(.opacity)
            }
        }
        .frame(width: sheetWidth, height: sheetHeight, alignment: .top)
        .clipShape(Toolbar.shape)
        .surface(Toolbar.shape, fill: surfaceColor, radius: 12, y: 5)
        .opacity(state.isExpanded ? 1 : 0)
    }

    private func trail(of entry: LibraryEntry) -> some View {
        EntryTrail(entry: entry)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.gray)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, state.mode.isNote ? 30 : 24)
            .frame(height: Height.trail, alignment: .bottom)
    }

    @ViewBuilder private var content: some View {
        switch state.mode {
        case .search:
            searchContent
        case .note(let session):
            NotchNoteContent(bridge: bridge, session: session)
                .id(session.id)
        case .screenshot(let session):
            NotchScreenshotContent(bridge: bridge, session: session)
                .id(session.id)
        }
    }

    private var searchContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if bridge.isSearchActive {
                if bridge.matches.isEmpty {
                    NoMatchesNotice(query: bridge.query.trimmingCharacters(in: .whitespaces), isCompact: true)
                        .padding(.horizontal, rowMetrics.edgeInset)
                        .frame(height: matchesHeight)
                } else {
                    cardRow(entries: bridge.matches)
                        .frame(height: matchesHeight)
                }

                sectionTitle("Similar", count: bridge.similar.count, isLoading: bridge.isSearchingMeaning)
                    .padding(.top, Height.sectionGap)

                if !bridge.similar.isEmpty {
                    cardRow(entries: bridge.similar)
                        .frame(height: similarHeight)
                }
            } else {
                sectionTitle("Recent")

                if bridge.isLoaded && bridge.matches.isEmpty {
                    Text("No items in your library yet")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.gray)
                        .padding(.horizontal, rowMetrics.edgeInset)
                        .frame(height: recentHeight, alignment: .leading)
                } else {
                    cardRow(entries: bridge.matches)
                        .frame(height: recentHeight)
                }
            }
        }
        .padding(.top, Height.top)
        .padding(.bottom, Height.bottom)
    }

    private func sectionTitle(_ title: String, count: Int = 0, isLoading: Bool = false) -> some View {
        SectionTitle(title, count: count, isLoading: isLoading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, rowMetrics.edgeInset)
            .frame(height: Height.header)
    }

    private func cardRow(entries: [LibraryEntry]) -> some View {
        LibraryGrid(
            presentation: .row(rowMetrics),
            entries: entries,
            fetchImage: { [weak bridge] file, maxSide in
                await bridge?.fetchThumbnail(file: file, maxSide: maxSide)
            },
            query: bridge.query,
            userTags: bridge.userTags,
            allowsSelection: false,
            allowsPinDrag: true,
            open: onOpenEntry,
            pick: { tag in
                bridge.query = tag
            },
            pin: { entry in
                bridge.togglePin(entry.id)
                state.toast.show(entry.isPinned ? "Unpinned" : "Pinned", symbol: entry.isPinned ? "pin.slash" : "pin")
            },
            move: { entry, previous, next in
                bridge.movePin(entry, after: previous, before: next)
            },
            dragging: { active in
                isDragging = active
                if active {
                    bridge.holdUpdates()
                } else {
                    bridge.releaseUpdates()
                }
            },
            delete: { entry in
                bridge.deleteItem(entry.id)
                state.toast.show("Deleted", symbol: "trash")
            },
            toggleTag: { ids, tag, add in
                for id in ids {
                    bridge.toggleTag(id, tag: tag, add: add)
                }
                state.toast.show(add ? "Tagged #\(tag)" : "Removed #\(tag)", symbol: "number")
            },
            copyText: { entry in
                bridge.copyText(entry.id)
                state.toast.show("Text copied")
            },
            copyImage: { entry in
                if let file = entry.picture?.file {
                    bridge.copyImage(file)
                    state.toast.show("Image copied")
                }
            },
            copyLink: { entry in
                if let link = entry.link {
                    Clipboard.copy(link.absoluteString)
                    state.toast.show("Link copied")
                }
            }
        )
    }

    @ViewBuilder private var floatingBottomBar: some View {
        switch state.mode {
        case .search:
            floatingSearchBar
        case .note(let session):
            HStack(spacing: Toolbar.gap) {
                backButton
                FormattingToolbar(controller: session.controller)
                ToolButton(symbol: "square.on.square", help: "Copy text") {
                    Clipboard.copy(session.draft.text)
                    state.toast.show("Text copied")
                }
                .toolbarGroup()
                openButton
            }
            .confirming(state.toast)
        case .screenshot(let session):
            HStack(spacing: Toolbar.gap) {
                backButton
                HStack(spacing: Toolbar.itemSpacing) {
                    if !session.capturedText.isEmpty {
                        ToolButton(
                            symbol: session.showsText ? "photo" : "text.alignleft",
                            help: session.showsText ? "Show screenshot" : "Show captured text",
                            isActive: session.showsText
                        ) {
                            session.showsText.toggle()
                        }
                        BarDivider()
                    }
                    if let file = session.entry.picture?.file {
                        ToolButton(symbol: "photo", help: "Copy image") {
                            bridge.copyImage(file)
                            state.toast.show("Image copied")
                        }
                    }
                    if !session.capturedText.isEmpty {
                        ToolButton(symbol: "square.on.square", help: "Copy text") {
                            Clipboard.copy(session.capturedText)
                            state.toast.show("Text copied")
                        }
                    }
                }
                .toolbarGroup()
                openButton
            }
            .confirming(state.toast)
        }
    }

    private var backButton: some View {
        ToolButton(symbol: "arrow.left", help: "Back to search (esc)", action: onBackToSearch)
            .toolbarGroup()
    }

    private var openButton: some View {
        OpenInRiverButton(icon: bridge.riverAppIcon, action: onOpenInRiver)
            .toolbarGroup()
    }

    private var floatingSearchBar: some View {
        HStack(spacing: Toolbar.gap) {
            SearchGroup(focus: focusSearch) {
                NotchSearchField(
                    text: Bindable(bridge).query,
                    placeholder: "Search",
                    focusToken: state.searchFocusToken,
                    onEscape: handleEscape
                )
            } status: {
                SearchStatus(
                    readiness: searchReadiness, count: bridge.isSearchActive ? bridge.matches.count + bridge.similar.count : nil,
                    retry: bridge.retryModel
                )
            }

            ToolButton(symbol: "square.and.pencil", help: "New note") {
                onStartNewNote()
            }
            .toolbarGroup()

            openButton
        }
        .confirming(state.toast)
    }

    private var searchReadiness: SearchReadiness {
        switch bridge.modelStatus {
        case .ready: .ready
        case .preparing: .preparing
        case .downloading(let fraction): .downloading(fraction)
        case .failed: .failed
        }
    }

    private func focusSearch() {
        state.searchFocusToken += 1
    }

    private func handleEscape() {
        switch state.mode {
        case .search:
            if !bridge.query.isEmpty {
                bridge.query = ""
                focusSearch()
            } else {
                onDismiss()
            }
        case .note(let session):
            if session.openedDirectly {
                onDismiss()
            } else {
                onBackToSearch()
            }
        case .screenshot:
            onBackToSearch()
        }
    }
}

private struct NotchNoteContent: View {
    let bridge: NotchBridge
    let session: NotchNoteSession

    var body: some View {
        ZStack(alignment: .top) {
            if session.draft.isGone {
                ContentUnavailableView("This note is gone", systemImage: "trash")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MarkdownEditor(
                    text: Bindable(session.draft).body,
                    title: Bindable(session.draft).title,
                    isLoaded: session.draft.isLoaded,
                    arePicturesLoaded: session.draft.isLoaded,
                    pictures: session.draft.pictures,
                    library: nil,
                    loadThumbnail: { [weak bridge] file, maxSide in
                        guard let data = await bridge?.fetchThumbnailData(file: file, maxSide: maxSide) else { return nil }
                        return (data, "image/png")
                    },
                    controller: session.controller,
                    prepared: nil
                ) {
                    session.isEditorShown = true
                    if session.isNew {
                        session.controller.focusTitle()
                    }
                }
                if !session.isEditorShown {
                    Palette.page
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            if !session.isNew {
                await session.draft.loadExisting()
            }
        }
    }
}

private struct NotchScreenshotContent: View {
    let bridge: NotchBridge
    let session: NotchScreenshotSession

    var body: some View {
        Group {
            if !session.isLoaded {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if session.showsText && !session.capturedText.isEmpty {
                ScrollView {
                    Text(session.capturedText)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 16)
                }
            } else if let image = session.image {
                let isLong = PreparedScreenshot.isLong(session.entry.picture?.aspect ?? 1.5)
                if isLong {
                    ScrollView {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge))
                            .padding(.horizontal, 24)
                            .padding(.vertical, 14)
                    }
                } else {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(.rect(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge))
                        .padding(.horizontal, 24)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ContentUnavailableView("Picture unavailable", systemImage: "photo")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            guard !session.isLoaded else { return }
            async let detailTask = bridge.loadItem(session.entry.id)
            let image: CGImage? = if let picture = session.entry.picture {
                await bridge.fetchThumbnail(file: picture.file, maxSide: 1600)
            } else {
                nil
            }
            let detail = await detailTask
            session.image = image
            session.capturedText = detail?.capturedText ?? ""
            session.isLoaded = true
        }
    }
}

private struct OpenInRiverButton: View {
    let icon: NSImage?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 22, height: 22)
            } else {
                Image(systemName: "arrow.up.right")
            }
        }
        .buttonStyle(.icon(isFilled: false, size: Toolbar.buttonSize, font: Toolbar.symbol, corner: Toolbar.buttonCorner))
        .help("Open in River")
        .accessibilityLabel("Open in River")
    }
}

private struct NotchSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusToken: Int
    let onEscape: () -> Void

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onEscape: () -> Void
        var lastFocusToken = -1

        init(text: Binding<String>, onEscape: @escaping () -> Void) {
            self.text = text
            self.onEscape = onEscape
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                onEscape()
                return true
            }
            return false
        }
    }

    final class ContainerView: NSView {
        let field = NSTextField()
        private let placeholderText: String

        init(placeholder: String) {
            placeholderText = placeholder
            super.init(frame: .zero)
            field.isBezeled = false
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            field.font = .systemFont(ofSize: 14)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.setAccessibilityLabel(placeholder)
            addSubview(field)
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: leadingAnchor),
                field.trailingAnchor.constraint(equalTo: trailingAnchor),
                field.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            applyAppearance()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyAppearance()
            if window != nil {
                Task { @MainActor [weak self] in
                    self?.focus()
                }
            }
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyAppearance()
        }

        func focus() {
            guard let window, window.canBecomeKey else { return }
            if !window.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            if window.firstResponder !== field.currentEditor() {
                window.makeFirstResponder(field)
            }
            if let editor = field.currentEditor() as? NSTextView {
                let end = (field.stringValue as NSString).length
                editor.selectedRange = NSRange(location: end, length: 0)
            }
        }

        private func applyAppearance() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                field.textColor = Palette.inkColor
                field.placeholderAttributedString = NSAttributedString(
                    string: placeholderText,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 14),
                        .foregroundColor: Palette.grayColor,
                    ]
                )
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onEscape: onEscape)
    }

    func makeNSView(context: Context) -> ContainerView {
        let view = ContainerView(placeholder: placeholder)
        view.field.delegate = context.coordinator
        view.field.stringValue = text
        context.coordinator.lastFocusToken = focusToken
        return view
    }

    func updateNSView(_ view: ContainerView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onEscape = onEscape
        if view.field.stringValue != text {
            view.field.stringValue = text
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            Task { @MainActor in
                view.focus()
            }
        }
    }
}
