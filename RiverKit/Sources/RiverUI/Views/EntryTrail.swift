#if os(macOS)
import AppKit
#endif
import RiverDesign
import RiverLibrary
import SwiftUI

public struct EntryTrail: View {
    private let entry: LibraryEntry
    private let sources: [SourceLink]
    private let showsLink: Bool

    public init(_ entry: LibraryEntry, sources: [SourceLink] = [], showsLink: Bool = true) {
        self.entry = entry
        self.sources = sources
        self.showsLink = showsLink
    }

    public var body: some View {
        HStack(spacing: 8) {
            if let app = entry.app {
                SourceApp(name: app, bundleID: entry.appID, link: entry.link)
            }
            Text(entry.day)
                .padding(.leading, entry.app == nil ? 0 : 2)
            if showsLink {
                if sources.count > 1 {
                    Text("·")
                    SourcesValue(sources: sources, page: entry.link, site: entry.site)
                } else if let link = entry.link, let site = entry.site {
                    Text("·")
                    LinkValue(link: link, site: site)
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Palette.gray)
        .lineLimit(1)
    }
}

#if os(macOS)
private struct SourceApp: View {
    let name: String
    let bundleID: String?
    let link: URL?
    @State private var appURL: URL?
    @State private var icon: NSImage?
    @State private var isHovered = false

    var body: some View {
        Group {
            if let appURL {
                Button {
                    open(in: appURL)
                } label: {
                    SourceAppBadge(name: name, opens: true, isHovered: isHovered, icon: icon.map(Image.init(nsImage:)))
                }
                .buttonStyle(.plain)
                .help(link == nil ? "Open \(name)" : "Open in \(name)")
                .onHover { isHovered = $0 }
            } else {
                SourceAppBadge(name: name, opens: false, isHovered: isHovered, icon: icon.map(Image.init(nsImage:)))
            }
        }
        .fixedSize()
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .task(id: bundleID) {
            appURL = bundleID.flatMap(AppIcons.url(for:))
            icon = bundleID.flatMap(AppIcons.icon(for:))
        }
    }

    private func open(in appURL: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        if let link {
            NSWorkspace.shared.open([link], withApplicationAt: appURL, configuration: configuration)
        } else {
            NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
        }
    }
}
#else
private struct SourceApp: View {
    let name: String
    let bundleID: String?
    let link: URL?
    @Environment(\.openURL) private var openURL
    @Environment(\.iconLibrary) private var iconLibrary
    @State private var icon: CGImage?

    var body: some View {
        Group {
            if let link {
                Button {
                    openURL(link)
                } label: {
                    SourceAppBadge(name: name, opens: true, icon: badgeIcon)
                }
                .buttonStyle(.plain)
            } else {
                SourceAppBadge(name: name, opens: false, icon: badgeIcon)
            }
        }
        .fixedSize()
        .task(id: bundleID) {
            guard let bundleID, let iconLibrary else {
                icon = nil
                return
            }
            icon = AppIcons.cachedIcon(for: bundleID)
            if icon == nil {
                icon = await AppIcons.loadIcon(for: bundleID, from: iconLibrary)
            }
        }
    }

    private var badgeIcon: Image? {
        (icon ?? bundleID.flatMap(AppIcons.cachedIcon(for:))).map { Image(decorative: $0, scale: 1) }
    }
}
#endif
