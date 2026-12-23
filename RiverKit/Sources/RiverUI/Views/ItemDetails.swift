#if os(macOS)
import AppKit
#endif
import RiverDesign
import RiverLibrary
import SwiftUI

public struct ItemFacts: View {
    public let library: Library
    public let entry: LibraryEntry
    public let picked: String?
    @Binding public var isAddingTag: Bool
    public let pick: (String) -> Void
    @State private var sources: [SourceLink] = []

    public init(library: Library, entry: LibraryEntry, picked: String?, isAddingTag: Binding<Bool>, pick: @escaping (String) -> Void) {
        self.library = library
        self.entry = entry
        self.picked = picked
        _isAddingTag = isAddingTag
        self.pick = pick
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if sources.count > 1 {
                SourcesRow(sources: sources)
            } else if let link = entry.link, let site = entry.site {
                FactRow(label: "Link") {
                    LinkValue(link: link, site: site)
                }
            }
            TagStrip(library: library, entry: entry, picked: picked, isAdding: $isAddingTag, pick: pick)
                .padding(.top, entry.site == nil && sources.count < 2 ? 0 : 12)
        }
        .task(id: entry.id) {
            sources = (try? await library.sources(of: entry.id)) ?? []
        }
    }
}

private struct SourcesRow: View {
    let sources: [SourceLink]
    @State private var isExpanded = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                Hovering { isHovered, _ in
                    HStack(alignment: .center, spacing: 16) {
                        Text("Sources")
                            .foregroundStyle(Palette.gray)
                            .fixedSize()
                        Spacer(minLength: 0)
                        HStack(spacing: 5) {
                            Text("\(sources.count) posts")
                                .foregroundStyle(isHovered ? Palette.ink : Palette.body)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Palette.gray)
                                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        }
                    }
                    .frame(minHeight: 20)
                    .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Hide post links" : "Show post links")

            VStack(alignment: .leading, spacing: 0) {
                if isExpanded {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(sources.enumerated()), id: \.offset) { item in
                                sourceLink(title: item.element.title, url: item.element.url)
                            }
                        }
                        .padding(.top, 8)
                    }
                    .frame(maxHeight: 150)
                    .scrollBounceBehavior(.basedOnSize)
                    .transition(.opacity)
                }
            }
            .clipped()
        }
        .font(.system(size: 13))
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
        }
    }

    private func sourceLink(title: String, url: URL) -> some View {
        HStack(spacing: 4) {
            Hovering { isHovered, _ in
                Button {
                    openURL(url)
                } label: {
                    Text(title)
                        .font(.system(size: 12))
                        .foregroundStyle(isHovered ? Palette.ink : Palette.body)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .underline(isHovered, color: Palette.gray.opacity(0.5))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: 20)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Open \(url.absoluteString) in your browser")
            }
            CopyButton(text: url.absoluteString, help: "Copy link")
                .padding(.trailing, -3)
        }
    }
}

public struct SourcesValue: View {
    public let sources: [SourceLink]
    public let page: URL?
    public let site: String?
    @Environment(\.openURL) private var openURL

    public init(sources: [SourceLink], page: URL? = nil, site: String? = nil) {
        self.sources = sources
        self.page = page
        self.site = site
    }

    public var body: some View {
        Menu {
            ForEach(Array(sources.enumerated()), id: \.offset) { source in
                Button(source.element.title) {
                    openURL(source.element.url)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("\(sources.count) posts")
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.gray)
            }
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Open one of the posts in your browser")
    }
}

public struct TagStrip: View {
    public let picked: String?
    @Binding public var isAdding: Bool
    public let pick: (String) -> Void
    @State private var tags: EntryTags

    public init(library: Library, entry: LibraryEntry, picked: String?, isAdding: Binding<Bool>, pick: @escaping (String) -> Void) {
        self.picked = picked
        _isAdding = isAdding
        self.pick = pick
        _tags = State(initialValue: EntryTags(library: library, entry: entry))
    }

    public init(
        library: Library, draft: Draft, initialTags: [String], picked: String?, isAdding: Binding<Bool>,
        pick: @escaping (String) -> Void
    ) {
        self.picked = picked
        _isAdding = isAdding
        self.pick = pick
        _tags = State(initialValue: EntryTags(library: library, draft: draft, initialTags: initialTags))
    }

    public var body: some View {
        TagList(
            names: tags.names,
            available: tags.available,
            picked: picked,
            isAdding: $isAdding,
            pick: pick,
            add: tags.add,
            remove: tags.remove
        )
        .task {
            await tags.follow()
        }
    }
}

public struct TagList: View {
    public let names: [String]
    public let available: [String]
    public let picked: String?
    @Binding public var isAdding: Bool
    public let isInline: Bool
    public let pick: (String) -> Void
    public let add: (String) -> Void
    public let remove: (String) -> Void

    public init(
        names: [String],
        available: [String] = [],
        picked: String?,
        isAdding: Binding<Bool>,
        isInline: Bool = false,
        pick: @escaping (String) -> Void,
        add: @escaping (String) -> Void,
        remove: @escaping (String) -> Void
    ) {
        self.names = names
        self.available = available
        self.picked = picked
        _isAdding = isAdding
        self.isInline = isInline
        self.pick = pick
        self.add = add
        self.remove = remove
    }

    private var availableTags: [String] {
        var merged = available
        for name in names where !merged.contains(name) {
            merged.append(name)
        }
        return merged
    }

    public var body: some View {
        if isInline {
            GeometryReader { proxy in
                inlineStrip(minWidth: proxy.size.width)
                    .defaultScrollAnchor(.trailing)
            }
            .frame(height: Control.small)
        } else {
            #if os(iOS)
            TagChipRow(tags: TagNames.ordered(names, picked: picked), add: { isAdding = true }, remove: remove, pick: pick)
                .sheet(isPresented: $isAdding) {
                    TagPickerSheet(names: names, available: availableTags, add: add, remove: remove)
                }
            #else
            HStack(spacing: 12) {
                Text("Tags")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.gray)
                    .fixedSize()
                HStack(spacing: 5) {
                    popoverAdder
                    ScrollView(.horizontal) {
                        HStack(spacing: 5) {
                            pills(TagNames.ordered(names, picked: picked))
                        }
                        .frame(height: Control.small)
                    }
                    .scrollIndicators(.never)
                    .animation(.easeOut(duration: 0.15), value: names)
                }
            }
            .frame(height: Control.small)
            #endif
        }
    }

    private func inlineStrip(minWidth: CGFloat) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                pills(Array(TagNames.ordered(names, picked: picked).reversed()))
                inlineAdder
            }
            .frame(height: Control.small)
            .frame(minWidth: minWidth, alignment: .trailing)
        }
        .scrollIndicators(.never)
        .animation(.bar, value: isAdding)
        .animation(.easeOut(duration: 0.15), value: names)
    }

    private func pills(_ tags: [String]) -> some View {
        ForEach(tags, id: \.self) { tag in
            TagPill(tag: tag, pick: { pick(tag) }, remove: { remove(tag) })
        }
    }

    #if !os(iOS)
    private var popoverAdder: some View {
        Button("Add tag", systemImage: "plus") { isAdding.toggle() }
            .labelStyle(.iconOnly)
            .buttonStyle(AddTagStyle(isActive: isAdding))
            .help("Add a tag")
            .popover(isPresented: $isAdding, arrowEdge: .bottom) {
                TagPickerList(
                    tags: availableTags,
                    mark: { names.contains($0) ? .all : .none },
                    toggle: { tag, shouldAdd in
                        if shouldAdd {
                            add(tag)
                        } else {
                            remove(tag)
                        }
                    },
                    create: add,
                    close: { isAdding = false }
                )
                .presentationBackground(Palette.raised)
                .presentationCompactAdaptation(.popover)
            }
    }
    #endif

    private var inlineAdder: some View {
        ZStack(alignment: .trailing) {
            if isAdding {
                NewTagField(isAdding: $isAdding, isGrowing: true, add: add)
                    .transition(.crossfade)
            } else {
                Button("Add tag", systemImage: "plus") { isAdding = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(AddTagStyle())
                    .help("Add a tag")
                    .transition(.crossfade)
            }
        }
        .frame(width: isAdding ? nil : TagPill.height, alignment: .trailing)
        .clipped()
    }
}

private struct FactRow<Value: View>: View {
    let label: String
    @ViewBuilder let value: Value

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Text(label)
                .foregroundStyle(Palette.gray)
                .fixedSize()
                .frame(minHeight: 20)
            Spacer(minLength: 0)
            value
                .foregroundStyle(Palette.ink)
                .frame(minHeight: 20)
                .layoutPriority(1)
        }
        .font(.system(size: 13))
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
        }
    }
}

public struct LinkValue: View {
    public let link: URL
    public let site: String
    @Environment(\.openURL) private var openURL

    public init(link: URL, site: String) {
        self.link = link
        self.site = site
    }

    public var body: some View {
        HStack(spacing: 4) {
            Hovering { isHovered, _ in
                Button {
                    openURL(link)
                } label: {
                    Text(site)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .underline(isHovered, color: Palette.gray.opacity(0.5))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Open \(link.absoluteString) in your browser")
            }
            CopyButton(text: link.absoluteString, help: "Copy link")
                .padding(.trailing, -3)
        }
    }
}

public struct CopyButton: View {
    public let text: String
    public let help: String
    @State private var isCopied = false

    public init(text: String, help: String) {
        self.text = text
        self.help = help
    }

    public var body: some View {
        Button(isCopied ? "Copied" : help, systemImage: isCopied ? "checkmark" : "square.on.square", action: copy)
            .buttonStyle(GlyphButtonStyle(tint: isCopied ? Palette.good : nil))
            .contentTransition(.symbolEffect(.replace))
            .help(help)
    }

    private func copy() {
        Clipboard.copy(text)
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            isCopied = false
        }
    }
}

public struct TagPill: View {
    public static let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
    public static let height: CGFloat = 20

    public let tag: String
    public let pick: () -> Void
    public let remove: () -> Void
    @State private var isHovered = false

    public init(tag: String, pick: @escaping () -> Void, remove: @escaping () -> Void) {
        self.tag = tag
        self.pick = pick
        self.remove = remove
    }

    public var body: some View {
        HStack(spacing: 0) {
            Button(action: pick) {
                Text("#\(tag)")
                    .lineLimit(1)
                    .padding(.leading, 7)
                    .padding(.trailing, 3)
                    .frame(height: Self.height)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Show everything tagged \(tag)")
            Button("Remove \(tag)", systemImage: "xmark", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.system(size: 8, weight: .bold))
                .frame(width: 16, height: Self.height)
                .contentShape(.rect)
                .opacity(isHovered ? 0.9 : 0.45)
                .padding(.trailing, 2)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(isHovered ? Palette.ink : Palette.body)
        .background(isHovered ? Palette.hover : Palette.chip, in: Self.shape)
        .fixedSize()
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

public struct SourceAppBadge: View {
    public let name: String
    public let opens: Bool
    public let isHovered: Bool
    public let icon: Image?

    public init(name: String, opens: Bool, isHovered: Bool = false, icon: Image? = nil) {
        self.name = name
        self.opens = opens
        self.isHovered = isHovered
        self.icon = icon
    }

    public var body: some View {
        HStack(spacing: 5) {
            if let icon {
                icon
                    .resizable()
                    .frame(width: 14, height: 14)
            }
            Text(name)
                .lineLimit(1)
            if opens {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(isHovered ? 0.9 : 0.45)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(isHovered ? Palette.ink : Palette.body)
        .padding(.leading, icon == nil ? 7 : 4)
        .padding(.trailing, opens ? 6 : 7)
        .frame(height: TagPill.height)
        .background(isHovered ? Palette.hover : Palette.chip, in: TagPill.shape)
        .contentShape(.rect)
    }
}

private struct NewTagField: View {
    @Binding var isAdding: Bool
    var isGrowing = false
    let add: (String) -> Void
    @State private var draft = ""
    @State private var typedWidth: CGFloat = 0
    #if os(macOS)
    @State private var isHovering = false
    @State private var focusToken = 0
    @State private var clicks = ClickAway()
    #else
    @FocusState private var isFocused: Bool
    #endif

    var body: some View {
        HStack(spacing: 1) {
            Text("#")
                .foregroundStyle(Palette.gray)
            field
        }
        .font(.system(size: 12))
        .frame(maxWidth: isGrowing ? nil : .infinity, alignment: .leading)
        .padding(.horizontal, 2)
        .frame(height: Control.small)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.faint)
                .frame(height: 1)
                .padding(.bottom, 1)
        }
        .contentShape(.rect)
        #if os(macOS)
        .onHover { isHovering = $0 }
        .onTapGesture { focusToken += 1 }
        .onAppear {
            draft = ""
            focusToken += 1
            clicks.start {
                if !isHovering {
                    commit()
                    finish()
                }
            }
        }
        .onDisappear(perform: clicks.stop)
        #else
        .onAppear {
            draft = ""
            Task { isFocused = true }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                commit()
                finish()
            }
        }
        #endif
    }

    private var field: some View {
        #if os(macOS)
        MacTagTextField(
            text: $draft,
            focusToken: focusToken,
            onSubmit: submit,
            onCancel: finish,
            onEndEditing: {
                commit()
                finish()
            }
        )
        .frame(width: isGrowing ? min(max(typedWidth + 10, 44), 136) : nil)
        .frame(maxWidth: isGrowing ? nil : .infinity, alignment: .leading)
        .background {
            if isGrowing {
                Text(draft)
                    .lineLimit(1)
                    .fixedSize()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { typedWidth = $0 }
            }
        }
        #else
        TextField("", text: $draft)
            .plainTextInput()
            .textInputAutocapitalization(.never)
            .foregroundStyle(Palette.ink)
            .focused($isFocused)
            .accessibilityLabel("New tag")
            .onSubmit(commit)
            .frame(width: isGrowing ? min(max(typedWidth + 10, 44), 136) : nil)
            .background {
                if isGrowing {
                    Text(draft)
                        .lineLimit(1)
                        .fixedSize()
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { typedWidth = $0 }
                }
            }
        #endif
    }

    private func submit() {
        let name = TagNames.draft(draft)
        draft = ""
        guard !name.isEmpty else {
            finish()
            return
        }
        add(name)
        #if os(macOS)
        focusToken += 1
        #else
        isFocused = true
        #endif
    }

    private func commit() {
        let name = TagNames.draft(draft)
        draft = ""
        guard !name.isEmpty else { return }
        add(name)
        #if !os(macOS)
        isFocused = true
        #endif
    }

    private func finish() {
        #if os(macOS)
        clicks.stop()
        #endif
        draft = ""
        isAdding = false
    }
}

#if os(macOS)
struct MacTagTextField: NSViewRepresentable {
    @Binding var text: String
    let focusToken: Int
    var placeholder: String = ""
    var fontSize: CGFloat = 12
    var fontWeight: NSFont.Weight = .regular
    var accessibilityLabel: String = "New tag"
    let onSubmit: () -> Void
    let onCancel: () -> Void
    var onMove: ((Int) -> Void)? = nil
    var onEndEditing: (() -> Void)? = nil

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onSubmit: () -> Void
        var onCancel: () -> Void
        var onMove: ((Int) -> Void)?
        var onEndEditing: (() -> Void)?
        var lastFocusToken = -1
        var isFinished = false

        init(
            text: Binding<String>,
            onSubmit: @escaping () -> Void,
            onCancel: @escaping () -> Void,
            onMove: ((Int) -> Void)?,
            onEndEditing: (() -> Void)?
        ) {
            self.text = text
            self.onSubmit = onSubmit
            self.onCancel = onCancel
            self.onMove = onMove
            self.onEndEditing = onEndEditing
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let onEndEditing, !isFinished else { return }
            isFinished = true
            onEndEditing()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                onSubmit()
                let updated = text.wrappedValue
                if textView.string != updated {
                    textView.string = updated
                    let end = (updated as NSString).length
                    textView.selectedRange = NSRange(location: end, length: 0)
                }
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if onEndEditing != nil {
                    isFinished = true
                }
                onCancel()
                return true
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)), let onMove {
                onMove(1)
                return true
            }
            if commandSelector == #selector(NSResponder.moveUp(_:)), let onMove {
                onMove(-1)
                return true
            }
            return false
        }
    }

    final class ContainerView: NSView {
        let field = NSTextField()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            field.isBezeled = false
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            field.font = .systemFont(ofSize: 12)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.setAccessibilityLabel("New tag")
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
            if window.firstResponder !== field.currentEditor() {
                window.makeFirstResponder(field)
            }
            if let editor = field.currentEditor() as? NSTextView {
                let end = (editor.string as NSString).length
                editor.selectedRange = NSRange(location: end, length: 0)
            }
        }

        private func applyAppearance() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                field.textColor = Palette.inkColor
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onSubmit: onSubmit, onCancel: onCancel, onMove: onMove, onEndEditing: onEndEditing)
    }

    func makeNSView(context: Context) -> ContainerView {
        let view = ContainerView(frame: .zero)
        view.field.delegate = context.coordinator
        view.field.font = .systemFont(ofSize: fontSize, weight: fontWeight)
        view.field.placeholderString = placeholder.isEmpty ? nil : placeholder
        view.field.setAccessibilityLabel(accessibilityLabel)
        view.field.stringValue = text
        context.coordinator.lastFocusToken = focusToken
        return view
    }

    func updateNSView(_ view: ContainerView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onSubmit = onSubmit
        context.coordinator.onCancel = onCancel
        context.coordinator.onMove = onMove
        context.coordinator.onEndEditing = onEndEditing
        view.field.font = .systemFont(ofSize: fontSize, weight: fontWeight)
        view.field.placeholderString = placeholder.isEmpty ? nil : placeholder
        view.field.setAccessibilityLabel(accessibilityLabel)
        if let editor = view.field.currentEditor() as? NSTextView {
            if editor.string != text {
                editor.string = text
                let end = (text as NSString).length
                editor.selectedRange = NSRange(location: end, length: 0)
            }
        } else if view.field.stringValue != text {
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
#endif

private struct AddTagStyle: ButtonStyle {
    var isActive = false

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(isActive || isHovered ? Palette.ink : Palette.gray)
                .frame(width: TagPill.height, height: TagPill.height)
                .background(isActive || isHovered ? Palette.chip : .clear, in: TagPill.shape)
                .overlay(TagPill.shape.strokeBorder(Palette.faint, style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])))
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(.rect)
        }
    }
}

private struct GlyphButtonStyle: ButtonStyle {
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint ?? (isHovered ? Palette.ink : Palette.gray))
                .frame(width: 20, height: 20)
                .background(isHovered ? Palette.chip : .clear, in: Control.chip)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(.rect)
        }
    }
}

#if os(macOS)
@MainActor
public final class ClickAway {
    private var monitor: Any?

    public init() {}

    public func start(_ action: @escaping @MainActor () -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            MainActor.assumeIsolated {
                if !Self.isInEditedField(event) {
                    action()
                }
            }
            return event
        }
    }

    public func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    private static func isInEditedField(_ event: NSEvent) -> Bool {
        guard let window = event.window, let editor = window.firstResponder as? NSTextView,
              let hit = window.contentView?.hitTest(event.locationInWindow) else { return false }
        if hit === editor {
            return true
        }
        guard let field = editor.delegate as? NSView else { return false }
        return hit.isDescendant(of: field)
    }
}
#endif
