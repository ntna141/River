import SwiftUI

public struct SelectionTagPicker: View {
    private enum Mark {
        case none, some, all
    }

    public let tags: [String]
    public let selected: [LibraryEntry]
    public let toggle: (String, Bool) -> Void
    public let create: (String) -> Void
    public let close: () -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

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

    private var normalisedDraft: String {
        TagNames.draft(draft)
    }

    private var matchingTags: [String] {
        let term = normalisedDraft
        guard !term.isEmpty else { return tags }
        return tags.filter { $0.localizedStandardContains(term) }
    }

    private var canCreate: Bool {
        let name = normalisedDraft
        return !name.isEmpty && !tags.contains(name)
    }

    private var listHeight: CGFloat {
        let count = matchingTags.count + (canCreate ? 1 : 0)
        return min(CGFloat(count) * Control.height + CGFloat(max(count - 1, 0)) * 2, 210)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("#")
                    .font(Control.strong)
                    .foregroundStyle(Palette.gray)
                TextField("Find or create tag", text: $draft)
                    .plainTextInput()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .font(Control.label)
                    .foregroundStyle(Palette.ink)
                    .focused($isFocused)
                    .onSubmit(submit)
                    #if os(macOS)
                    .onExitCommand(perform: close)
                    #endif
            }
            .padding(.horizontal, 8)
            .frame(height: Control.height)
            .background(Palette.chip, in: Control.shape)

            if matchingTags.isEmpty && !canCreate {
                Text("Type a name to create a tag")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.gray)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(matchingTags, id: \.self) { tag in
                            row(for: tag)
                        }
                        if canCreate {
                            createRow(named: normalisedDraft)
                        }
                    }
                }
                .frame(height: listHeight)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(8)
        .frame(width: 224)
        .onAppear {
            Task { isFocused = true }
        }
    }

    private func mark(for tag: String) -> Mark {
        let count = selected.filter { $0.topics.contains(tag) }.count
        if count == 0 {
            return .none
        }
        return count == selected.count ? .all : .some
    }

    private func row(for tag: String) -> some View {
        let state = mark(for: tag)
        return Button {
            toggle(tag, state != .all)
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
                        .foregroundStyle(state == .all || isHovered ? Palette.ink : Palette.body)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: Control.height)
                .background(isHovered ? Palette.chip : .clear, in: Control.shape)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }

    private func createRow(named name: String) -> some View {
        Button {
            create(name)
            draft = ""
        } label: {
            Hovering { isHovered, _ in
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.gray)
                        .frame(width: 12, height: 12)
                    Text("Create #\(name)")
                        .font(Control.label)
                        .foregroundStyle(isHovered ? Palette.ink : Palette.body)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: Control.height)
                .background(isHovered ? Palette.chip : .clear, in: Control.shape)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }

    private func submit() {
        let name = normalisedDraft
        guard !name.isEmpty else { return }
        if tags.contains(name) {
            toggle(name, mark(for: name) != .all)
        } else {
            create(name)
        }
        draft = ""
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

public struct FormattingToolbar: View {
    public let controller: MarkdownEditor.Controller

    public init(controller: MarkdownEditor.Controller) {
        self.controller = controller
    }

    public var body: some View {
        HStack(spacing: Toolbar.itemSpacing) {
            ToolButton(symbol: "bold", help: "Bold", weight: .regular) { controller.wrap("**") }
            ToolButton(symbol: "italic", help: "Italic") { controller.wrap("*") }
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
