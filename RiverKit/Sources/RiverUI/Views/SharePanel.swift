import RiverDesign
import SwiftUI

public struct ShareButton: View {
    public enum Place: Sendable {
        case toolbar, sheet
    }

    private let session: any Shareable
    private let place: Place

    public init(_ session: any Shareable, in place: Place = .toolbar) {
        self.session = session
        self.place = place
    }

    public var body: some View {
        Group {
            switch place {
            case .toolbar:
                ToolButton(symbol: "square.and.arrow.up", help: "Share", isActive: session.isSharing, action: session.toggleSharing)
            case .sheet:
                Button("Share", systemImage: "square.and.arrow.up", action: session.toggleSharing)
                    .buttonStyle(.icon)
                    .help("Share")
            }
        }
        .background { ShareAnchor(sheet: session.shareSheet) }
        .disabled(!session.canShare)
        .opacity(session.canShare ? 1 : 0.4)
    }
}

public struct SharePanel: View {
    private let session: any Shareable
    private let toast: Toast
    private let edge: HorizontalEdge

    public init(_ session: any Shareable, toast: Toast, edge: HorizontalEdge = .trailing) {
        self.session = session
        self.toast = toast
        self.edge = edge
    }

    public var body: some View {
        let corner = edge == .leading ? Alignment.bottomLeading : .bottomTrailing
        ZStack(alignment: corner) {
            if session.isSharing {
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
                    session.closeSharing()
                    toast.copyText(content.text)
                }
            }
            if let image = content.image {
                PanelRow(title: "Copy image", symbol: "photo") {
                    session.closeSharing()
                    Task { toast.copied(await image.copy()) }
                }
            }
            if let link = content.link {
                PanelRow(title: "Copy link", symbol: "link") {
                    session.closeSharing()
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
            PanelRow(title: "Share…", symbol: "square.and.arrow.up") {
                session.closeSharing()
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
    }

    private func save(_ make: @escaping @MainActor () async throws -> ExportedFiles) {
        session.closeSharing()
        Task {
            do {
                session.shareSheet.export(try await make())
            } catch {
                toast.fail("Could not export")
            }
        }
    }
}

public struct ShareDismissArea: View {
    private let session: any Shareable

    public init(_ session: any Shareable) {
        self.session = session
    }

    public var body: some View {
        if session.isSharing {
            Color.clear
                .contentShape(.rect)
                .ignoresSafeArea()
                .onTapGesture(perform: session.closeSharing)
                .accessibilityHidden(true)
        }
    }
}
