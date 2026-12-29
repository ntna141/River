import RiverDesign
import RiverLibrary
import SwiftUI

public struct OptionsButton: View {
    public enum Place: Sendable {
        case toolbar, sheet
    }

    private let session: any ItemSession
    private let place: Place

    public init(_ session: any ItemSession, in place: Place = .toolbar) {
        self.session = session
        self.place = place
    }

    public var body: some View {
        Group {
            switch place {
            case .toolbar:
                Button(action: session.toggleOptions) { OptionsIcon(size: Toolbar.labelSize * 1.1) }
                    .buttonStyle(.icon(isFilled: session.isShowingOptions, size: Toolbar.buttonSize, corner: Toolbar.buttonCorner))
            case .sheet:
                Button(action: session.toggleOptions) { OptionsIcon(size: 14) }
                    .buttonStyle(.icon)
            }
        }
        .help("Options")
        .accessibilityLabel("Options")
        .background { ShareAnchor(sheet: session.shareSheet) }
        .disabled(!session.hasOptions)
        .opacity(session.hasOptions ? 1 : 0.4)
    }
}

public struct OptionsPanel: View {
    private let session: any ItemSession
    private let toast: Toast
    private let edge: HorizontalEdge

    public init(_ session: any ItemSession, toast: Toast, edge: HorizontalEdge = .trailing) {
        self.session = session
        self.toast = toast
        self.edge = edge
    }

    public var body: some View {
        let corner = edge == .leading ? Alignment.bottomLeading : .bottomTrailing
        ZStack(alignment: corner) {
            if session.isShowingOptions {
                rows(for: session.shareContent)
                    .padding(Toolbar.padding)
                    .frame(width: 236)
                    .floating()
                    .padding(.bottom, Toolbar.gap)
                    .transition(.bar(from: edge == .leading ? .bottomLeading : .bottomTrailing))
            }
        }
    }

    private func rows(for content: ShareContent) -> some View {
        VStack(spacing: 0) {
            if content.hasText {
                PanelRow(title: "Copy text", symbol: "square.on.square") {
                    session.closeOptions()
                    toast.copyText(content.text)
                }
            }
            if let image = content.image {
                PanelRow(title: "Copy image", symbol: "photo") {
                    session.closeOptions()
                    Task { toast.copied(await image.copy()) }
                }
            }
            if let link = content.link {
                PanelRow(title: "Copy link", symbol: "link") {
                    session.closeOptions()
                    toast.copyLink(link)
                }
            }
            if let export = content.export {
                PanelRow(title: "Export PDF…", symbol: "doc.richtext") {
                    toast.show("Making PDF", symbol: "doc.richtext")
                    save { try await export.pdf() }
                }
                PanelRow(title: "Export Markdown…", symbol: "doc.plaintext") {
                    save { try await export.markdown() }
                }
            }
            if !content.isEmpty {
                PanelRow(title: "Share…", symbol: "square.and.arrow.up") {
                    session.closeOptions()
                    Task {
                        let items = await content.items()
                        if items.isEmpty {
                            toast.fail("Could not share")
                        } else {
                            session.shareSheet.present(items)
                        }
                    }
                }
            }
            if session.canDelete {
                PanelRow(title: "Delete \(session.itemName)…", symbol: "trash", isDestructive: true, action: session.askDelete)
            }
        }
    }

    private func save(_ make: @escaping @MainActor () async throws -> ExportedFiles) {
        session.closeOptions()
        Task {
            do {
                session.shareSheet.export(try await make())
            } catch {
                toast.fail("Could not export")
            }
        }
    }
}

public struct OptionsDismissArea: View {
    private let session: any ItemSession

    public init(_ session: any ItemSession) {
        self.session = session
    }

    public var body: some View {
        if session.isShowingOptions {
            Color.clear
                .contentShape(.rect)
                .ignoresSafeArea()
                .onTapGesture(perform: session.closeOptions)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    public func deleteQuestion(
        _ session: any ItemSession, delete: @escaping @MainActor (Item.ID) async -> Bool
    ) -> some View {
        overlay { DeleteQuestion(session: session, delete: delete) }
    }
}

private struct DeleteQuestion: View {
    let session: any ItemSession
    let delete: @MainActor (Item.ID) async -> Bool

    var body: some View {
        ZStack {
            if session.isAskingDelete {
                DeleteConfirmDialog(
                    count: 1, name: session.itemName, cancel: session.closeOptions,
                    confirm: { Task { await session.confirmDelete(delete) } }
                )
                .transition(.opacity)
                .onAppear(perform: endTyping)
            }
        }
        .onDisappear(perform: session.closeOptions)
    }

    private func endTyping() {
        #if os(macOS)
        NSApp.keyWindow?.makeFirstResponder(nil)
        #else
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
}
