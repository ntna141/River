import RiverDesign
import RiverLibrary
import SwiftUI

public struct RecentlyDeletedRow: View {
    private let library: Library
    @State private var isOpen = false

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        SettingsRow("Recently Deleted", symbol: "trash") {
            Button("Open") { isOpen = true }
                .buttonStyle(.raised)
        }
        .sheet(isPresented: $isOpen) {
            RecentlyDeleted(library: library)
        }
    }
}

private struct RecentlyDeleted: View {
    let library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Item] = []
    @State private var pictures: [Item.ID: LibraryEntry.Picture] = [:]
    @State private var isConfirming = false
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Recently Deleted", close: { dismiss() }, isEscapeOn: !isConfirming)
            if items.isEmpty {
                Text("Nothing here")
                    .font(Control.label)
                    .foregroundStyle(Palette.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            DeletedItemRow(library: library, item: item, picture: pictures[item.id]) { restore(item) }
                        }
                    }
                    .padding(.horizontal, 24)
                }
                HStack(spacing: 12) {
                    Text(failure ?? "Items are deleted for good after 30 days.")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.gray)
                    Spacer(minLength: 0)
                    Button("Empty") { isConfirming = true }
                        .buttonStyle(.raised)
                }
                .padding(EdgeInsets(top: 12, leading: 24, bottom: 20, trailing: 24))
            }
        }
        #if os(macOS)
        .frame(width: 480, height: 440)
        #endif
        .background(Palette.raised.ignoresSafeArea())
        .overlay {
            if isConfirming {
                ConfirmDialog(
                    title: "Empty Recently Deleted?",
                    detail: "This permanently removes \(items.count == 1 ? "1 item" : "\(items.count) items") from all your devices.",
                    confirmTitle: "Empty", isDestructive: true,
                    cancel: { isConfirming = false }, confirm: empty
                )
            }
        }
        .task {
            for await _ in await library.updates() {
                guard let found = try? await library.trashed() else { continue }
                pictures = await LibraryModel.pictures(of: found.map(\.id), in: library)
                items = found
            }
        }
    }

    private func restore(_ item: Item) {
        Task {
            do {
                try await library.restore([item.id])
                failure = nil
            } catch {
                failure = "Could not restore the item."
            }
        }
    }

    private func empty() {
        isConfirming = false
        let ids = items.map(\.id)
        Task {
            do {
                try await library.delete(ids)
                failure = nil
            } catch {
                failure = "Could not delete the items."
            }
        }
    }
}

private struct DeletedItemRow: View {
    private static let side: CGFloat = 36

    let library: Library
    let item: Item
    let picture: LibraryEntry.Picture?
    let restore: () -> Void
    @State private var image: CGImage?

    var body: some View {
        let entry = LibraryEntry(item: item, snippet: "", picture: picture)
        HStack(spacing: 12) {
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: entry.kind == .link ? "link" : entry.kind == .file ? "doc" : entry.kind == .screen ? "photo" : "doc.text")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.gray)
                }
            }
            .frame(width: Self.side, height: Self.side)
            .background(Palette.well)
            .clipShape(Control.shape)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title == "Untitled" && !entry.excerpt.isEmpty ? entry.excerpt : entry.title)
                    .font(Control.label)
                    .foregroundStyle(Palette.ink)
                if let trashed = item.trashed {
                    Text("Deleted \(trashed.formatted(.dateTime.day().month()))")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.gray)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            Button("Restore", action: restore)
                .buttonStyle(.raised)
        }
        .padding(.vertical, 6)
        .task(id: picture?.file) {
            guard let picture else { return }
            image = try? await library.thumbnail(of: picture.file, maxSide: 144)
        }
    }
}
