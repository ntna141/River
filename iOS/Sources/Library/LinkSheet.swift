import RiverDesign
import RiverLibrary
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LinkSheet: View {
    private static let height: CGFloat = 216

    let save: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var isRejected = false
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: "New link", close: { dismiss() })
            HStack(spacing: 7) {
                Image(systemName: "link")
                    .font(Toolbar.symbol)
                    .foregroundStyle(Palette.gray)
                    .accessibilityHidden(true)
                TextField("", text: $typed, prompt: Text("Paste or type a link").foregroundStyle(Palette.gray))
                    .plainTextInput()
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.ink)
                    .focused($isTyping)
                    .onSubmit(submit)
                    .accessibilityLabel("Link")
                if typed.isEmpty {
                    PasteControl(paste: fill)
                        .fixedSize()
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(height: 44)
            .background {
                Control.shape
                    .fill(Palette.chip)
                    .onTapGesture { isTyping = true }
            }
            .padding(EdgeInsets(top: 4, leading: 24, bottom: 0, trailing: 24))
            ZStack(alignment: .leading) {
                if isRejected {
                    Text("That isn't a web address.")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.gray)
                }
            }
            .padding(.horizontal, 36)
            .frame(height: 32)
            Button("Save link", action: submit)
                .buttonStyle(WideButtonStyle(tone: .filled))
                .disabled(WebAddress.url(from: typed) == nil)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
        .presentationDetents([.height(Self.height)])
        .task { isTyping = true }
        .onChange(of: typed) { isRejected = false }
    }

    private func submit() {
        guard let url = WebAddress.url(from: typed) else {
            isRejected = !typed.isEmpty
            isTyping = true
            return
        }
        dismiss()
        save(url)
    }

    private func fill(_ text: String) {
        typed = WebAddress.url(from: text)?.absoluteString ?? text
        isTyping = true
    }
}

private struct PasteControl: UIViewRepresentable {
    private static let field = UIColor {
        $0.userInterfaceStyle == .dark
            ? UIColor(red: 44 / 255, green: 44 / 255, blue: 46 / 255, alpha: 1)
            : UIColor(white: 241 / 255, alpha: 1)
    }

    let paste: (String) -> Void

    func makeCoordinator() -> Receiver {
        Receiver()
    }

    func makeUIView(context: Context) -> UIPasteControl {
        let look = UIPasteControl.Configuration()
        look.displayMode = .iconOnly
        look.cornerStyle = .fixed
        look.cornerRadius = Control.tight
        look.baseBackgroundColor = Self.field
        look.baseForegroundColor = Palette.grayColor
        let control = UIPasteControl(configuration: look)
        control.target = context.coordinator
        return control
    }

    func updateUIView(_ control: UIPasteControl, context: Context) {
        context.coordinator.receive = paste
    }

    final class Receiver: UIResponder {
        var receive: ((String) -> Void)?

        override init() {
            super.init()
            pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.url.identifier, UTType.plainText.identifier])
        }

        override func paste(itemProviders: [NSItemProvider]) {
            guard let provider = itemProviders.first else { return }
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in self.finish(url?.absoluteString) }
            } else {
                _ = provider.loadObject(ofClass: String.self) { text, _ in self.finish(text) }
            }
        }

        private nonisolated func finish(_ text: String?) {
            guard let text else { return }
            Task { @MainActor in receive?(text) }
        }
    }
}
