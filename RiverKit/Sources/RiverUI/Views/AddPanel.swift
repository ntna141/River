import RiverDesign
import RiverLibrary
import SwiftUI
import UniformTypeIdentifiers

public struct AddPanel: View {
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
            PanelRow(title: "Import file", symbol: "doc", hint: "⇧⌘I", action: importFiles)
            PanelRow(title: "New link", symbol: "link") { isAddingLink = true }
            PanelRow(title: "New note", symbol: "square.and.pencil", hint: "⌘N", action: newNote)
        }
        .padding(Toolbar.padding)
        .frame(width: 216)
    }

    private var linkField: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: PanelRow.fontSize, weight: .medium))
                    .foregroundStyle(Palette.gray)
                    .accessibilityHidden(true)
                TextField("", text: $typed, prompt: Text("Paste a link").foregroundStyle(Palette.gray))
                    .plainTextInput()
                    .font(.system(size: PanelRow.fontSize))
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
            .frame(height: PanelRow.height)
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
