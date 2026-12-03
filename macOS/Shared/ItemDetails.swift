import AppKit
import RiverCore
import SwiftUI

struct EntryTrail: View {
    let entry: LibraryEntry
    var showsLink = true

    var body: some View {
        HStack(spacing: 8) {
            if let app = entry.app {
                SourceApp(name: app, bundleID: entry.appID, link: entry.link)
            }
            Text(entry.day)
                .padding(.leading, entry.app == nil ? 0 : 2)
            if showsLink, let link = entry.link, let site = entry.site {
                Text("·")
                LinkValue(link: link, site: site)
            }
        }
    }
}

struct SourceApp: View {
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

@MainActor
enum AppIcons {
    private static var urls: [String: URL] = [:]
    private static var icons: [String: NSImage] = [:]
    private static var missing: Set<String> = []

    static func url(for bundleID: String) -> URL? {
        if let url = urls[bundleID] {
            return url
        }
        guard !missing.contains(bundleID), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            missing.insert(bundleID)
            return nil
        }
        urls[bundleID] = url
        return url
    }

    static func icon(for bundleID: String) -> NSImage? {
        if let icon = icons[bundleID] {
            return icon
        }
        guard let url = url(for: bundleID) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }
}
