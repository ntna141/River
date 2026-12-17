import SwiftUI

public enum TagPickerMark: Equatable, Sendable {
    case none, some, all
}

public struct TagPickerList: View {
    public let tags: [String]
    public let mark: (String) -> TagPickerMark
    public let toggle: (String, Bool) -> Void
    public let create: (String) -> Void
    public let close: () -> Void

    @State private var draft = ""
    @State private var highlighted: Int?
    @State private var isPromptingNew = false
    #if os(macOS)
    @State private var focusToken = 0
    #else
    @FocusState private var isFocused: Bool
    #endif

    public init(
        tags: [String],
        mark: @escaping (String) -> TagPickerMark,
        toggle: @escaping (String, Bool) -> Void,
        create: @escaping (String) -> Void,
        close: @escaping () -> Void
    ) {
        self.tags = tags
        self.mark = mark
        self.toggle = toggle
        self.create = create
        self.close = close
    }

    private var normalisedDraft: String {
        TagNames.draft(draft)
    }

    private var matchingTags: [String] {
        TagNames.matching(tags, for: draft)
    }

    private var showsCreateRow: Bool {
        let name = normalisedDraft
        return name.isEmpty || !tags.contains(name)
    }

    private var totalRows: Int {
        matchingTags.count + (showsCreateRow ? 1 : 0)
    }

    private var tagsHeight: CGFloat {
        let count = matchingTags.count
        return min(CGFloat(count) * Control.height + CGFloat(max(count - 1, 0)) * 2, 186)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("#")
                    .font(Control.strong)
                    .foregroundStyle(Palette.gray)
                inputField
            }
            .padding(.horizontal, 8)
            .frame(height: Control.height)
            .background(Palette.chip, in: Control.shape)
            .overlay {
                if isPromptingNew {
                    Control.shape
                        .strokeBorder(Palette.edge, lineWidth: 1)
                }
            }

            if !matchingTags.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(matchingTags.enumerated()), id: \.element) { index, tag in
                                row(for: tag, index: index)
                                    .id(index)
                            }
                        }
                    }
                    .frame(height: tagsHeight)
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: highlighted) { _, index in
                        if let index, index < matchingTags.count {
                            proxy.scrollTo(index, anchor: .center)
                        }
                    }
                }
            }

            if showsCreateRow {
                if !matchingTags.isEmpty {
                    Rectangle()
                        .fill(Palette.line)
                        .frame(height: 1)
                        .padding(.horizontal, 4)
                }
                createRow(named: normalisedDraft, index: matchingTags.count)
            }
        }
        .padding(8)
        .frame(width: 224)
        .onChange(of: draft) { _, next in
            highlighted = nil
            if !next.isEmpty {
                isPromptingNew = false
            }
        }
        .onAppear {
            #if os(macOS)
            focusToken += 1
            #else
            Task { isFocused = true }
            #endif
        }
    }

    private var placeholder: String {
        isPromptingNew ? "New tag name" : "Find or create tag"
    }

    @ViewBuilder private var inputField: some View {
        #if os(macOS)
        MacTagTextField(
            text: $draft,
            focusToken: focusToken,
            placeholder: placeholder,
            fontSize: 13,
            onSubmit: submit,
            onCancel: close,
            onMove: moveHighlight
        )
        #else
        TextField(placeholder, text: $draft)
            .plainTextInput()
            .textInputAutocapitalization(.never)
            .font(Control.label)
            .foregroundStyle(Palette.ink)
            .focused($isFocused)
            .onSubmit(submit)
        #endif
    }

    private func row(for tag: String, index: Int) -> some View {
        let state = mark(tag)
        let isSelected = highlighted == index
        return Button {
            isPromptingNew = false
            toggle(tag, state != .all)
            refocus()
        } label: {
            Hovering { isHovered, _ in
                HStack(spacing: 8) {
                    Group {
                        switch state {
                        case .all:
                            Image(systemName: "checkmark")
                                .foregroundStyle(Palette.ink)
                        case .some:
                            Image(systemName: "minus")
                                .foregroundStyle(Palette.gray)
                        case .none:
                            Color.clear
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 12, height: 12)
                    Text("#\(tag)")
                        .font(Control.label)
                        .foregroundStyle(state == .all || isHovered || isSelected ? Palette.ink : Palette.body)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: Control.height)
                .background(isHovered || isSelected ? Palette.chip : .clear, in: Control.shape)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }

    private func createRow(named name: String, index: Int) -> some View {
        let isSelected = highlighted == index
        let title = name.isEmpty ? "Create new tag" : "Create #\(name)"
        return Button {
            activateCreate(name)
        } label: {
            Hovering { isHovered, _ in
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.gray)
                        .frame(width: 12, height: 12)
                    Text(title)
                        .font(Control.label)
                        .foregroundStyle(isHovered || isSelected ? Palette.ink : Palette.body)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: Control.height)
                .background(isHovered || isSelected ? Palette.chip : .clear, in: Control.shape)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }

    private func activateCreate(_ name: String) {
        if name.isEmpty {
            isPromptingNew = true
            highlighted = nil
            refocus()
            return
        }
        create(name)
        draft = ""
        highlighted = nil
        isPromptingNew = false
        refocus()
    }

    private func moveHighlight(_ delta: Int) {
        let count = totalRows
        guard count > 0 else {
            highlighted = nil
            return
        }
        if let current = highlighted {
            highlighted = (current + delta + count) % count
        } else {
            highlighted = delta > 0 ? 0 : count - 1
        }
    }

    private func submit() {
        if let index = highlighted {
            if index < matchingTags.count {
                let tag = matchingTags[index]
                isPromptingNew = false
                toggle(tag, mark(tag) != .all)
                draft = ""
                highlighted = nil
                refocus()
                return
            }
            if index == matchingTags.count, showsCreateRow {
                activateCreate(normalisedDraft)
                return
            }
        }
        let name = normalisedDraft
        guard !name.isEmpty else {
            close()
            return
        }
        if tags.contains(name) {
            toggle(name, mark(name) != .all)
        } else {
            create(name)
        }
        draft = ""
        highlighted = nil
        isPromptingNew = false
        refocus()
    }

    private func refocus() {
        #if os(macOS)
        focusToken += 1
        #else
        Task { isFocused = true }
        #endif
    }
}

public struct SelectionTagPicker: View {
    public let tags: [String]
    public let selected: [LibraryEntry]
    public let toggle: (String, Bool) -> Void
    public let create: (String) -> Void
    public let close: () -> Void

    public init(
        tags: [String],
        selected: [LibraryEntry],
        toggle: @escaping (String, Bool) -> Void,
        create: @escaping (String) -> Void,
        close: @escaping () -> Void
    ) {
        self.tags = tags
        self.selected = selected
        self.toggle = toggle
        self.create = create
        self.close = close
    }

    public var body: some View {
        TagPickerList(
            tags: tags,
            mark: mark(for:),
            toggle: toggle,
            create: create,
            close: close
        )
    }

    private func mark(for tag: String) -> TagPickerMark {
        let count = selected.filter { $0.topics.contains(tag) }.count
        if count == 0 {
            return .none
        }
        return count == selected.count ? .all : .some
    }
}

public struct SelectionToolbar: View {
    public let count: Int
    public let isTagPickerOpen: Bool
    public let toggleTagPicker: () -> Void
    public let deleteSelected: () -> Void
    public let clearSelection: (() -> Void)?

    public init(
        count: Int,
        isTagPickerOpen: Bool,
        toggleTagPicker: @escaping () -> Void,
        deleteSelected: @escaping () -> Void,
        clearSelection: (() -> Void)?
    ) {
        self.count = count
        self.isTagPickerOpen = isTagPickerOpen
        self.toggleTagPicker = toggleTagPicker
        self.deleteSelected = deleteSelected
        self.clearSelection = clearSelection
    }

    public var body: some View {
        HStack(spacing: Toolbar.itemSpacing) {
            Text(count == 0 ? "Select items" : "\(count) selected")
                .font(Toolbar.strong)
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
            if clearSelection == nil {
                Spacer(minLength: 12)
            } else {
                BarDivider()
            }
            Group {
                ToolButton(letter: "#", help: "Tag selected items", weight: .semibold, isActive: isTagPickerOpen, action: toggleTagPicker)
                ToolButton(symbol: "trash", help: "Delete selected items", action: deleteSelected)
            }
            .disabled(count == 0)
            .opacity(count == 0 ? 0.35 : 1)
            if let clearSelection {
                BarDivider()
                ToolButton(symbol: "xmark", help: "Clear selection", action: clearSelection)
            }
        }
        .toolbarGroup()
    }
}

#if os(iOS)
private struct EditorColorButton: View {
    let controller: MarkdownEditor.Controller
    @State private var isOpen = false

    var body: some View {
        ToolButton(symbol: "highlighter", help: "Highlight and text color", isActive: isOpen) {
            isOpen.toggle()
        }
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                row("Highlight", kind: "mark", colors: [
                    ("yellow", .yellow), ("green", .green), ("blue", .blue), ("purple", .purple), ("pink", .pink),
                ])
                Divider()
                row("Text color", kind: "span", colors: [
                    ("orange", .orange), ("green", .green), ("blue", .blue), ("purple", .purple), ("red", .red),
                ])
            }
            .padding(12)
            .fixedSize()
            .presentationCompactAdaptation(.popover)
        }
    }

    private func row(_ title: String, kind: String, colors: [(String, Color)]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Toolbar.strong)
                .padding(.leading, 8)
            HStack(spacing: 0) {
                ForEach(colors, id: \.0) { name, color in
                    Button {
                        apply(kind, name)
                    } label: {
                        Circle()
                            .fill(color)
                            .frame(width: 26, height: 26)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("\(title), \(name)")
                }
                Button {
                    apply(kind, "")
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.title2)
                        .foregroundStyle(Palette.gray)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(kind == "mark" ? "Clear highlight" : "Default text color")
            }
            .buttonStyle(.plain)
        }
    }

    private func apply(_ kind: String, _ name: String) {
        isOpen = false
        controller.color(kind, name)
    }
}
#endif

public struct FormattingToolbar: View {
    public let controller: MarkdownEditor.Controller

    public init(controller: MarkdownEditor.Controller) {
        self.controller = controller
    }

    public var body: some View {
        HStack(spacing: Toolbar.itemSpacing) {
            ToolButton(symbol: "bold", help: "Bold", weight: .regular) { controller.wrap("**") }
            ToolButton(symbol: "italic", help: "Italic") { controller.wrap("*") }
            #if os(iOS)
            EditorColorButton(controller: controller)
            #endif
            ToolButton(symbol: "chevron.left.forwardslash.chevron.right", help: "Code") { controller.wrap("`") }
            ToolButton(symbol: "link", help: "Link") { controller.link() }
            BarDivider()
            ToolButton(letter: "H", help: "Heading", weight: .regular) { controller.prefix("## ") }
            ToolButton(symbol: "quote.bubble", help: "Quote") { controller.prefix("> ") }
            ToolButton(symbol: "list.bullet", help: "List") { controller.prefix("- ") }
        }
        .toolbarGroup()
    }
}

public struct FloatingMenuRow: View {
    public let title: String
    public var isChecked = false
    public let action: () -> Void

    public init(_ title: String, isChecked: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isChecked = isChecked
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Hovering { isHovered, _ in
                HStack(spacing: 8) {
                    Text(title)
                        .font(Control.strong)
                        .foregroundStyle(isChecked || isHovered ? Palette.ink : Palette.gray)
                        .lineLimit(1)
                    Spacer(minLength: 10)
                }
                .padding(.horizontal, 11)
                .frame(height: Control.height + 4)
                .background(isChecked || isHovered ? Palette.chip : .clear, in: Control.shape)
                .contentShape(Control.shape)
            }
        }
        .buttonStyle(.plain)
    }
}
