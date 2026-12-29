#if os(macOS)
import AppKit
import ScreenCaptureKit

public struct CatchTarget: Sendable {
    public let pid: pid_t
    public let windowID: CGWindowID
    public let frame: CGRect
    public let title: String
    public let appName: String
    public let bundleID: String?
    public let bundleURL: URL?
    public let launchDate: Date?
}

public enum WindowCapture {
    public enum Failure: Error {
        case notAllowed
        case noWindow
        case unreadable
    }

    @MainActor
    public static func frontTarget() throws -> CatchTarget {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let target = target(of: app)
        else { throw Failure.noWindow }
        return target
    }

    @MainActor
    public static func regionTarget(inRiver: Bool = false) throws -> CatchTarget {
        guard let app = NSWorkspace.shared.frontmostApplication,
              inRiver || app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { throw Failure.noWindow }
        return target(of: app) ?? CatchTarget(
            pid: app.processIdentifier,
            windowID: kCGNullWindowID,
            frame: .zero,
            title: "",
            appName: app.localizedName ?? "",
            bundleID: app.bundleIdentifier,
            bundleURL: app.bundleURL,
            launchDate: app.launchDate
        )
    }

    @MainActor
    public static func target(of app: NSRunningApplication) -> CatchTarget? {
        frontWindow(of: app.processIdentifier).map { window in
            CatchTarget(
                pid: app.processIdentifier,
                windowID: window.id,
                frame: window.frame,
                title: window.title,
                appName: app.localizedName ?? "",
                bundleID: app.bundleIdentifier,
                bundleURL: app.bundleURL,
                launchDate: app.launchDate
            )
        }
    }

    @concurrent
    public static func capture(_ target: CatchTarget) async throws -> CGImage {
        guard CGPreflightScreenCaptureAccess() else { throw Failure.notAllowed }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == target.windowID }) else { throw Failure.noWindow }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int(filter.contentRect.width * scale)
        configuration.height = Int(filter.contentRect.height * scale)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }

    private static func frontWindow(of pid: pid_t) -> (id: CGWindowID, frame: CGRect, title: String)? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return choose(from: windows.compactMap(CandidateWindow.init), pid: pid)
            .map { ($0.id, $0.frame, $0.title) }
    }

    struct CandidateWindow: Equatable {
        let id: CGWindowID
        let pid: pid_t
        let layer: Int
        let alpha: Double
        let frame: CGRect
        let title: String

        init(id: CGWindowID, pid: pid_t, layer: Int = 0, alpha: Double = 1, frame: CGRect, title: String = "") {
            self.id = id
            self.pid = pid
            self.layer = layer
            self.alpha = alpha
            self.frame = frame
            self.title = title
        }

        init?(_ info: [String: Any]) {
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = (info[kCGWindowBounds as String] as? NSDictionary)
                      .flatMap({ CGRect(dictionaryRepresentation: $0 as CFDictionary) })
            else { return nil }
            self.init(
                id: id, pid: pid, layer: info[kCGWindowLayer as String] as? Int ?? 0,
                alpha: info[kCGWindowAlpha as String] as? Double ?? 1, frame: bounds,
                title: info[kCGWindowName as String] as? String ?? ""
            )
        }
    }

    static let stripSize: CGFloat = 100

    static func choose(from windows: [CandidateWindow], pid: pid_t) -> CandidateWindow? {
        var group: [CandidateWindow] = []
        for window in windows where window.layer == 0 {
            guard window.pid == pid else {
                if group.isEmpty { continue } else { break }
            }
            guard window.alpha > 0, window.frame.width > 40, window.frame.height > 40 else { continue }
            group.append(window)
        }
        let whole = group.filter { $0.frame.width >= stripSize && $0.frame.height >= stripSize }
        return whole.first { window in !whole.contains { isBar(window.frame, over: $0.frame) } }
            ?? whole.first
            ?? group.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    static let barSize: CGFloat = 200

    static func isBar(_ bar: CGRect, over page: CGRect) -> Bool {
        bar.height < barSize && page.height > bar.height * 2
            && abs(bar.minX - page.minX) <= 2 && abs(bar.width - page.width) <= 2
            && bar.minY <= page.minY + 2 && bar.maxY >= page.minY - 2
    }
}
#endif
