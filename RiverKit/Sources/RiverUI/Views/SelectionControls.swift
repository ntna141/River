import RiverDesign
import RiverEditor
import SwiftUI

public enum TagPickerMark: Equatable, Sendable {
    case none, some, all

    public init(_ tag: String, across entries: [LibraryEntry]) {
        let count = entries.filter { $0.topics.contains(tag) }.count
        self = count == 0 ? .none : count == entries.count ? .all : .some
    }
}

public struct TagPickerList: View {
    public let tags: [String]
    public let mark: (String) -> TagPickerMark
    public let toggle: (String, Bool) -> Void
    public let create: (String) -> Void
    public let close: () -> Void

    @State private var draft = ""
    @State private var highlighted: Int?
    @State private var isPromptingNew: Bool
    #if os(macOS)
    @State private var focusToken = 0
    #else
    @FocusState private var isFocused: Bool
    #endif

    public init(
        tags: [String],
        mark: @escaping (String) -> TagPickerMark,
        startsWithNewTag: Bool = false,
        toggle: @escaping (String, Bool) -> Void,
        create: @escaping (String) -> Void,
        close: @escaping () -> Void
    ) {
        self.tags = tags
        self.mark = mark
        _isPromptingNew = State(initialValue: startsWithNewTag)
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

    private var isTyping: Bool {
        !normalisedDraft.isEmpty
    }

    private var firstTagRow: Int {
        isTyping ? 0 : 1
    }

    private var createRowIndex: Int {
        isTyping ? matchingTags.count : 0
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

            if !isTyping {
                createRow(named: "")
                if !matchingTags.isEmpty {
                    separator
                }
            }

            if !matchingTags.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(matchingTags.enumerated()), id: \.element) { index, tag in
                                row(for: tag, index: firstTagRow + index)
                                    .id(firstTagRow + index)
                            }
                        }
                    }
                    .frame(height: tagsHeight)
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: highlighted) { _, index in
                        if let index, index >= firstTagRow {
                            proxy.scrollTo(index, anchor: .center)
                        }
                    }
                }
            }

            if isTyping, showsCreateRow {
                if !matchingTags.isEmpty {
                    separator
                }
                createRow(named: normalisedDraft)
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

    private var separator: some View {
        Rectangle()
            .fill(Palette.line)
            .frame(height: 1)
            .padding(.horizontal, 4)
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

    private func createRow(named name: String) -> some View {
        let isSelected = highlighted == createRowIndex
        let title = name.isEmpty ? "New tag" : "Create #\(name)"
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
            if showsCreateRow, index == createRowIndex {
                activateCreate(normalisedDraft)
                return
            }
            if index < totalRows {
                let tag = matchingTags[index - firstTagRow]
                isPromptingNew = false
                toggle(tag, mark(tag) != .all)
                draft = ""
                highlighted = nil
                refocus()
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
    public let startsWithNewTag: Bool
    public let toggle: (String, Bool) -> Void
    public let create: (String) -> Void
    public let close: () -> Void

    public init(
        tags: [String],
        selected: [LibraryEntry],
        startsWithNewTag: Bool = false,
        toggle: @escaping (String, Bool) -> Void,
        create: @escaping (String) -> Void,
        close: @escaping () -> Void
    ) {
        self.tags = tags
        self.selected = selected
        self.startsWithNewTag = startsWithNewTag
        self.toggle = toggle
        self.create = create
        self.close = close
    }

    public var body: some View {
        TagPickerList(
            tags: tags,
            mark: { TagPickerMark($0, across: selected) },
            startsWithNewTag: startsWithNewTag,
            toggle: toggle,
            create: create,
            close: close
        )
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
            .frostedPopover()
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

private struct MenuEntry: Identifiable {
    let icon: String
    let title: String
    var label: String?
    var hint = ""
    let apply: (MarkdownEditor.Controller) -> Void

    var id: String { label ?? title }
}

private struct InsertButton: View {
    private static let lines = [
        MenuEntry(icon: "textformat.size.larger", title: "Title", hint: "#") { $0.insert(.title) },
        MenuEntry(icon: "textformat.size.smaller", title: "Subhead", hint: "###") { $0.insert(.subhead) },
        MenuEntry(icon: "list.number", title: "Numbered", hint: "1.") { $0.insert(.numbered) },
        MenuEntry(icon: "text.quote", title: "Quote", hint: ">") { $0.insert(.quote) },
    ]
    private static let blocks = [
        MenuEntry(icon: "tablecells", title: "Table", hint: "| |") { $0.insert(.table) },
        MenuEntry(icon: "curlybraces", title: "Code block", hint: "```") { $0.insert(.code) },
        MenuEntry(icon: "minus", title: "Divider", hint: "---") { $0.insert(.divider) },
        MenuEntry(icon: "sum", title: "Formula", hint: "$$") { $0.insert(.formula) },
    ]
    private static let image = MenuEntry(icon: "photo", title: "Image", hint: "![]") { $0.insert(.image) }
    private static let words = [
        MenuEntry(icon: "strikethrough", title: "Strike", hint: "~~") { $0.wrap("~~") },
        MenuEntry(icon: "chevron.left.forwardslash.chevron.right", title: "Code", hint: "`") { $0.wrap("`") },
    ]

    let controller: MarkdownEditor.Controller

    var body: some View {
        MenuButton(symbol: "plus", help: "Add", controller: controller, sections: [
            ("Turn line into", Self.lines),
            ("Insert", Self.blocks + (controller.canPickImages ? [Self.image] : [])),
            ("Text", Self.words),
        ])
    }
}

private struct TableButton: View {
    private static let alignments = [
        MenuEntry(icon: "text.alignleft", title: "Left", label: "Align left") { $0.changeTable(.alignLeft) },
        MenuEntry(icon: "text.aligncenter", title: "Center", label: "Align center") { $0.changeTable(.alignCenter) },
        MenuEntry(icon: "text.alignright", title: "Right", label: "Align right") { $0.changeTable(.alignRight) },
    ]
    private static let deletions = [
        MenuEntry(icon: "rectangle.split.1x2", title: "Row", label: "Delete row") { $0.changeTable(.deleteRow) },
        MenuEntry(icon: "rectangle.split.2x1", title: "Column", label: "Delete column") { $0.changeTable(.deleteColumn) },
        MenuEntry(icon: "trash", title: "Whole table", label: "Delete table") { $0.changeTable(.delete) },
    ]

    let controller: MarkdownEditor.Controller

    var body: some View {
        MenuButton(symbol: "ellipsis", help: "More table options", controller: controller, sections: [
            ("Align column", Self.alignments), ("Delete", Self.deletions),
        ])
    }
}

private struct MenuButton: View {
    let symbol: String
    let help: String
    let controller: MarkdownEditor.Controller
    let sections: [(title: String, entries: [MenuEntry])]
    @State private var isOpen = false

    var body: some View {
        ToolButton(symbol: symbol, help: help, isActive: isOpen) {
            isOpen.toggle()
        }
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(sections, id: \.title) { section($0.title, $0.entries) }
            }
            .padding(8)
            .frame(width: 336)
            .frostedPopover()
            .presentationCompactAdaptation(.popover)
        }
    }

    private func section(_ title: String, _ entries: [MenuEntry]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.gray)
                .padding(EdgeInsets(top: 4, leading: 8, bottom: 2, trailing: 8))
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 2), GridItem(.flexible())], spacing: 0) {
                ForEach(entries) { entry in
                    Button {
                        isOpen = false
                        entry.apply(controller)
                    } label: {
                        row(entry)
                    }
                    .buttonStyle(InsertRowStyle())
                    .accessibilityLabel(entry.label ?? entry.title)
                }
            }
        }
    }

    private func row(_ entry: MenuEntry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: entry.icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.gray)
                .frame(width: 20)
            Text(entry.title)
                .font(.system(size: 14))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(entry.hint)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Palette.gray)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
    }
}

private struct InsertRowStyle: ButtonStyle {
    #if os(macOS)
    private static let height: CGFloat = 32
    #else
    private static let height: CGFloat = 40
    #endif

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
                .background(isHovered || configuration.isPressed ? Palette.chip : .clear, in: Control.shape)
                .contentShape(.rect)
        }
    }
}

public struct FormattingToolbar: View {
    public let controller: MarkdownEditor.Controller
    @Environment(\.isToolbarBare) private var isBare

    public init(controller: MarkdownEditor.Controller) {
        self.controller = controller
    }

    public var body: some View {
        if isBare {
            tools
                .animation(.bar, value: controller.isInTable)
        } else {
            MorphingBar(controller.isInTable) {
                tools
            }
        }
    }

    private var tools: some View {
        HStack(spacing: Toolbar.itemSpacing) {
            if controller.isInTable {
                tableTools
            } else {
                textTools
            }
        }
        .toolbarGroup()
    }

    @ViewBuilder private var textTools: some View {
        InsertButton(controller: controller)
        ToolButton(symbol: "bold", help: "Bold", weight: .regular) { controller.wrap("**") }
        ToolButton(symbol: "italic", help: "Italic") { controller.wrap("*") }
        EditorColorButton(controller: controller)
        ToolButton(symbol: "link", help: "Link") { controller.link() }
        BarDivider()
        ToolButton(letter: "H", help: "Heading", weight: .regular) { controller.prefix("## ") }
        ToolButton(symbol: "list.bullet", help: "List") { controller.prefix("- ") }
        ToolButton(symbol: "checklist", help: "Checklist") { controller.prefix("- [ ] ") }
    }

    @ViewBuilder private var tableTools: some View {
        ToolButton(title: "+ Row", help: "Add row") { controller.changeTable(.addRow) }
        ToolButton(title: "+ Column", help: "Add column") { controller.changeTable(.addColumn) }
        BarDivider()
        ToolButton(symbol: "bold", help: "Bold", weight: .regular) { controller.wrap("**") }
        ToolButton(symbol: "link", help: "Link") { controller.link() }
        BarDivider()
        TableButton(controller: controller)
    }
}
