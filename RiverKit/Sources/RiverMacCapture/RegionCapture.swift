#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO

public enum RegionCapture {
    @concurrent
    public static func picture() async throws -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else { throw WindowCapture.Failure.notAllowed }
        try await controlReleased()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try await select(into: file)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let source = CGImageSourceCreateWithData(try Data(contentsOf: file) as CFData, nil),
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
            process.arguments = ["-i", "-s", "-x", "-t", "png", file.path]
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
