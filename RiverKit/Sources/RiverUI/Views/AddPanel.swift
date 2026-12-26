import RiverDesign
import RiverLibrary
import SwiftUI
import UniformTypeIdentifiers

public struct AddPanel: View {
    #if os(macOS)
    private static let rowHeight: CGFloat = 36
    private static let fontSize: CGFloat = 14
    #else
    private static let rowHeight: CGFloat = 48
    private static let fontSize: CGFloat = 16
    #endif

    private let importFiles: () -> Void
    private let saveLink: (URL) -> Void
    private let newNote: () -> Void
    private let close: () -> Void
    @State private var isAddingLink = false
    @State private var typed = ""
    @State private var isRejected = false
    @FocusState private var isTyping: Bool

    public init(
        importFiles: @escaping () -> Void, saveLink: @escaping (URL) -> Void, newNote: @escaping () -> Void,
        close: @escaping () -> Void
    ) {
        self.importFiles = importFiles
        self.saveLink = saveLink
        self.newNote = newNote
        self.close = close
    }

    public var body: some View {
        MorphingBar(isAddingLink) {
            if isAddingLink {
                linkField
            } else {
                choices
            }
        }
    }

    private var choices: some View {
        VStack(spacing: 0) {
            choice("Import file", symbol: "doc", hint: "⇧⌘I", action: importFiles)
            choice("New link", symbol: "link") { isAddingLink = true }
            choice("New note", symbol: "square.and.pencil", hint: "⌘N", action: newNote)
        }
        .buttonStyle(AddRowStyle(height: Self.rowHeight))
        .padding(Toolbar.padding)
        .frame(width: 216)
    }

    private func choice(_ title: String, symbol: String, hint: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: Self.fontSize, weight: .medium))
                    .foregroundStyle(Palette.gray)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: Self.fontSize, weight: .medium))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                #if os(macOS)
                if let hint {
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.gray)
                }
                #endif
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
        }
        .accessibilityLabel(title)
    }

    private var linkField: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: Self.fontSize, weight: .medium))
                    .foregroundStyle(Palette.gray)
                    .accessibilityHidden(true)
                TextField("", text: $typed, prompt: Text("Paste a link").foregroundStyle(Palette.gray))
                    .plainTextInput()
                    .font(.system(size: Self.fontSize))
                    .foregroundStyle(Palette.ink)
                    .focused($isTyping)
                    .submitLabel(.done)
                    .onSubmit(save)
                    #if os(iOS)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    #else
                    .onExitCommand(perform: close)
                    #endif
                    .accessibilityLabel("Link")
                if typed.isEmpty {
                    PasteButton(supportedContentTypes: [.url, .plainText], payloadAction: paste)
                        .labelStyle(.titleOnly)
                        .buttonBorderShape(.roundedRectangle(radius: Control.corner))
                        .tint(Palette.ink)
                        .fixedSize()
                } else {
                    Button("Save", action: save)
                        .buttonStyle(.prominent)
                        .disabled(WebAddress.url(from: typed) == nil)
                }
            }
            .frame(height: Self.rowHeight)
            if isRejected {
                Text("That isn't a web address.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.gray)
                    .padding(.bottom, 8)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 9)
        .padding(.vertical, Toolbar.padding)
        .frame(width: 320)
        .onAppear {
            Task { isTyping = true }
        }
        .onChange(of: typed) { isRejected = false }
    }

    private func save() {
        guard let url = WebAddress.url(from: typed) else {
            isRejected = !typed.isEmpty
            isTyping = true
            return
        }
        saveLink(url)
    }

    private func paste(_ providers: [NSItemProvider]) {
        guard let provider = providers.first else { return }
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in fill(url?.absoluteString) }
        } else {
            _ = provider.loadObject(ofClass: String.self) { text, _ in fill(text) }
        }
    }

    nonisolated private func fill(_ text: String?) {
        guard let text else { return }
        Task { @MainActor in
            typed = WebAddress.url(from: text)?.absoluteString ?? text
            isTyping = true
        }
    }
}

private struct AddRowStyle: ButtonStyle {
    let height: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                .background(isHovered || configuration.isPressed ? Palette.chip : .clear, in: Control.shape)
                .contentShape(.rect)
        }
    }
}

#if os(iOS)
public struct AddButton: View {
    private let isOpen: Bool
    private let size: CGFloat
    private let toggle: () -> Void
    private let newNote: () -> Void
    @State private var isPressed = false

    public init(isOpen: Bool, size: CGFloat, toggle: @escaping () -> Void, newNote: @escaping () -> Void) {
        self.isOpen = isOpen
        self.size = size
        self.toggle = toggle
        self.newNote = newNote
    }

    public var body: some View {
        face(Palette.body)
            .scaleEffect(isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: isPressed)
            .onTapGesture(perform: toggle)
            .onLongPressGesture(minimumDuration: 0.35, perform: newNote) { isPressed = $0 }
            .accessibilityElement()
            .accessibilityLabel("Add")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, toggle)
            .accessibilityAction(named: "New note", newNote)
    }

    private func face(_ color: Color) -> some View {
        Image(systemName: "plus")
            .font(.system(size: size * 0.4, weight: .medium))
            .foregroundStyle(color)
            .rotationEffect(.degrees(isOpen ? 45 : 0))
            .frame(width: size, height: size)
            .floating()
            .contentShape(.rect)
            .animation(.bar, value: isOpen)
    }
}
#endif
