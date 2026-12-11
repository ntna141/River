import AppKit
import RiverCore
import RiverKit
import SwiftUI

struct EntryTrail: View {
    let entry: LibraryEntry
    var sources: [SourceLink] = []
    var showsLink = true

    var body: some View {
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
    private static var cgIcons: [String: CGImage] = [:]
    private static var inflightCG: [String: Task<CGImage?, Never>] = [:]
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

    static func cachedCGIcon(for bundleID: String, side: Int = 28) -> CGImage? {
        cgIcons["\(bundleID)-\(side)"]
    }

    static func loadCGIcon(for bundleID: String, side: Int = 28) async -> CGImage? {
        let key = "\(bundleID)-\(side)"
        if let cached = cgIcons[key] {
            return cached
        }
        if missing.contains(bundleID) {
            return nil
        }
        if let task = inflightCG[key] {
            return await task.value
        }
        let task = Task.detached(priority: .utility) { () -> (URL?, CGImage?) in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                return (nil, nil)
            }
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
            let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let ctx = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: bitmapInfo
            ) else { return (url, nil) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            icon.draw(
                in: NSRect(x: 0, y: 0, width: side, height: side),
                from: .zero, operation: .sourceOver, fraction: 1
            )
            NSGraphicsContext.restoreGraphicsState()
            return (url, ctx.makeImage())
        }
        let wrapped = Task<CGImage?, Never> {
            let (url, made) = await task.value
            if let url {
                urls[bundleID] = url
            } else {
                missing.insert(bundleID)
            }
            if let made {
                cgIcons[key] = made
            }
            inflightCG[key] = nil
            return made
        }
        inflightCG[key] = wrapped
        return await wrapped.value
    }
}
