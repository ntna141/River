#if os(macOS)
public import AppKit

@MainActor
public enum AppIcons {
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

    public static func cachedCGIcon(for bundleID: String, side: Int = 28) -> CGImage? {
        cgIcons["\(bundleID)-\(side)"]
    }

    public static func loadCGIcon(for bundleID: String, side: Int = 28) async -> CGImage? {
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
#endif
