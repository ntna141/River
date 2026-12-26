#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit

public enum RegionCapture {
    public enum Pick: Sendable {
        case region(CGRect, excludingPID: pid_t? = nil)
        case cancelled
        case fallback
    }

    struct DisplaySlice: Equatable, Sendable {
        let displayID: CGDirectDisplayID
        let sourceRect: CGRect
        let offset: CGRect
    }

    @concurrent
    public static func picture(selecting: @Sendable () async -> Pick) async throws -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else { throw WindowCapture.Failure.notAllowed }
        async let shareable = try? SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        switch await selecting() {
        case .region(let rect, let excludingPID):
            let content = if let loaded = await shareable { loaded } else {
                try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            }
            return try await capture(rect: rect, in: content, excludingPID: excludingPID)
        case .cancelled:
            return nil
        case .fallback:
            return try await picture()
        }
    }

    private static func capture(
        rect: CGRect, in shareable: SCShareableContent, excludingPID: pid_t?
    ) async throws -> CGImage? {
        let normalized = rect.standardized
        guard normalized.width >= 1, normalized.height >= 1 else { return nil }
        let found = slices(for: normalized, in: shareable.displays.map { ($0.displayID, $0.frame) })
        guard !found.isEmpty else { return nil }
        let displays = Dictionary(uniqueKeysWithValues: shareable.displays.map { ($0.displayID, $0) })
        let excluded = excludingPID.map { pid in shareable.applications.filter { $0.processID == pid } } ?? []
        if found.count == 1, let slice = found.first, let display = displays[slice.displayID] {
            return try await capture(slice, on: display, excluding: excluded).image
        }
        var parts: [(DisplaySlice, CGImage, CGFloat)] = []
        for slice in found {
            guard let display = displays[slice.displayID] else { continue }
            let captured = try await capture(slice, on: display, excluding: excluded)
            parts.append((slice, captured.image, captured.scale))
        }
        guard !parts.isEmpty else { return nil }
        let scale = parts.map(\.2).max() ?? 1
        let width = max(1, Int((normalized.width * scale).rounded()))
        let height = max(1, Int((normalized.height * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { throw WindowCapture.Failure.unreadable }
        for (slice, image, _) in parts {
            let drawRect = CGRect(
                x: slice.offset.minX * scale,
                y: CGFloat(height) - slice.offset.maxY * scale,
                width: slice.offset.width * scale,
                height: slice.offset.height * scale
            )
            context.draw(image, in: drawRect)
        }
        guard let combined = context.makeImage() else { throw WindowCapture.Failure.unreadable }
        return combined
    }

    static func slices(for rect: CGRect, in displays: [(id: CGDirectDisplayID, frame: CGRect)]) -> [DisplaySlice] {
        let normalized = rect.standardized
        guard normalized.width >= 1, normalized.height >= 1 else { return [] }
        return displays.compactMap { display in
            let overlap = normalized.intersection(display.frame)
            guard !overlap.isNull, overlap.width >= 1, overlap.height >= 1 else { return nil }
            let source = CGRect(
                x: overlap.minX - display.frame.minX,
                y: overlap.minY - display.frame.minY,
                width: overlap.width,
                height: overlap.height
            )
            let offset = CGRect(
                x: overlap.minX - normalized.minX,
                y: overlap.minY - normalized.minY,
                width: overlap.width,
                height: overlap.height
            )
            return DisplaySlice(displayID: display.id, sourceRect: source, offset: offset)
        }
    }

    private static func capture(
        _ slice: DisplaySlice, on display: SCDisplay, excluding applications: [SCRunningApplication]
    ) async throws -> (image: CGImage, scale: CGFloat) {
        let filter = SCContentFilter(display: display, excludingApplications: applications, exceptingWindows: [])
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = slice.sourceRect
        configuration.width = max(1, Int((slice.sourceRect.width * scale).rounded()))
        configuration.height = max(1, Int((slice.sourceRect.height * scale).rounded()))
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return (image, scale)
    }

    @concurrent
    public static func picture() async throws -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else { throw WindowCapture.Failure.notAllowed }
        try await controlReleased()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).tiff")
        defer { try? FileManager.default.removeItem(at: file) }
        try await select(into: file)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw WindowCapture.Failure.unreadable }
        return image
    }

    private static func controlReleased() async throws {
        while CGEventSource.flagsState(.combinedSessionState).contains(.maskControl) {
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    private static func select(into file: URL) async throws {
        try await withCheckedThrowingContinuation { (finished: CheckedContinuation<Void, any Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-i", "-s", "-x", "-t", "tiff", file.path]
            process.terminationHandler = { _ in finished.resume() }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                finished.resume(throwing: error)
            }
        }
    }
}
#endif
