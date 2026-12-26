#if os(macOS)
import AppKit
import RiverLibrary
import Testing
@testable import RiverUI

@Suite(.timeLimit(.minutes(1))) struct AppIconsTests {
    @Test func theMacSharesIconsOfAppsItHas() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-icons-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try Library(directory: directory)
        func add(_ app: String) async throws {
            try await library.add("caught", source: .app(name: app, bundleID: "com.apple.\(app)", window: nil, url: nil))
        }
        func icon(_ app: String) async throws -> Data {
            while true {
                if let icon = try await library.appIcon(for: "com.apple.\(app)") { return icon }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        try await add("finder")
        try await add("no-such-app")
        let sharing = Task { await AppIcons.share(with: library) }
        defer { sharing.cancel() }
        let finder = try #require(NSBitmapImageRep(data: try await icon("finder")))
        #expect(finder.pixelsWide == 84 && finder.pixelsHigh == 84)
        try await add("Safari")
        #expect(try await icon("Safari").count < 40_000)
        #expect(try await library.appsWithoutIcon() == ["com.apple.no-such-app"])
    }
}
#endif
