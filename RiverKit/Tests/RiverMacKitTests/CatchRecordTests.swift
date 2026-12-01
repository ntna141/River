#if os(macOS)
import CoreGraphics
import Foundation
import RiverKit
import Testing
@testable import RiverMacKit

struct CatchRecordTests {
    private func target(app: String, bundleID: String? = nil, title: String = "") -> CatchTarget {
        CatchTarget(
            pid: 1, windowID: 1, frame: .zero, title: title, appName: app, bundleID: bundleID, bundleURL: nil, launchDate: nil
        )
    }

    @Test func aBrowserCatchIsTaggedWithItsDomain() throws {
        let url = try #require(URL(string: "https://www.X.com/home?tab=1"))
        let record = CatchRecord(target: target(app: "Google Chrome", bundleID: "com.google.Chrome", title: "Home / X"), url: url)
        #expect(record.tags == ["x.com"])
        #expect(record.source == .app(name: "Google Chrome", bundleID: "com.google.Chrome", window: "Home / X", url: url))
    }

    @Test func otherAppsAreTaggedWithTheirName() {
        let record = CatchRecord(target: target(app: "Slack", title: ""), url: nil)
        #expect(record.tags == ["Slack"])
        #expect(record.source == .app(name: "Slack", bundleID: nil, window: nil, url: nil))
    }

    @Test func nonWebAddressesFallBackToTheAppName() throws {
        let url = try #require(URL(string: "file:///Users/me/notes.html"))
        let record = CatchRecord(target: target(app: "Safari"), url: url)
        #expect(record.tags == ["Safari"])
    }

    @Test func aBlankAppNameGivesNoTag() {
        let record = CatchRecord(target: target(app: "  "), url: nil)
        #expect(record.tags.isEmpty)
    }

    @Test func theScreenshotIsNamedAfterTheApp() {
        let encoded = EncodedCatch(file: URL(fileURLWithPath: "/tmp/x.heic"))
        let named = CatchRecord(target: target(app: "Slack"), url: nil)
        #expect(named.attachment(encoded) == Attachment(name: "Slack.heic", type: "public.heic", contents: encoded.file))
        let unnamed = CatchRecord(target: target(app: " "), url: nil)
        #expect(unnamed.attachment(encoded).name == "Window.heic")
    }

    @Test func aNoteShowsTheScreenshotUnderItsTitle() {
        let record = CatchRecord(target: target(app: "Google Chrome"), url: nil)
        #expect(record.note("# Attention\n\nThe dominant models") == "# Attention\n\n![](Google%20Chrome.heic)\n\nThe dominant models")
        #expect(record.note("# Attention") == "# Attention\n\n![](Google%20Chrome.heic)")
        #expect(record.note("The dominant models\n\n# Later") == "![](Google%20Chrome.heic)\n\nThe dominant models\n\n# Later")
        #expect(record.note("## Smaller\n\nwords") == "![](Google%20Chrome.heic)\n\n## Smaller\n\nwords")
    }

    @Test func theTitleIsThePageHeadingOrElseTheWindowTitle() {
        let record = CatchRecord(target: target(app: "Google Chrome", title: "Attention | arXiv"), url: nil)
        #expect(record.title(of: "# Attention Is All You Need\n\nThe dominant models") == "Attention Is All You Need")
        #expect(record.title(of: "The dominant models") == "Attention | arXiv")
        #expect(record.title() == "Attention | arXiv")
        #expect(record.note("The dominant models") == "# Attention | arXiv\n\n![](Google%20Chrome.heic)\n\nThe dominant models")
        let unnamed = CatchRecord(target: target(app: "Slack"), url: nil)
        #expect(unnamed.title() == "")
    }

    @Test func aPagesOwnTitleCanStandInForTheWindows() {
        let record = CatchRecord(target: target(app: "Google Chrome", title: "Chrome"), url: nil, window: "Attention | arXiv")
        #expect(record.title() == "Attention | arXiv")
        #expect(record.source == .app(name: "Google Chrome", bundleID: nil, window: "Attention | arXiv", url: nil))
    }

    @Test func theHeaderIsTheTitleAndThePicture() {
        let record = CatchRecord(target: target(app: "Google Chrome", title: "Attention"), url: nil)
        #expect(record.header == "# Attention\n\n![](Google%20Chrome.heic)")
        #expect(NotePicture.line(of: "Google Chrome.heic") == "![](Google%20Chrome.heic)")
    }

    @Test func catchEncoderSavesScreenshotsAsHeic() async throws {
        let context = try #require(CGContext(
            data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        let image = try #require(context.makeImage())
        let encoded = try await CatchEncoder.encode(image)
        defer { try? FileManager.default.removeItem(at: encoded.file) }
        #expect(encoded.type.identifier == "public.heic")
        #expect(encoded.file.pathExtension == "heic")

        let reencoded = try await CatchEncoder.encode(data: try Data(contentsOf: encoded.file))
        defer { try? FileManager.default.removeItem(at: reencoded.file) }
        #expect(reencoded.type.identifier == "public.heic")
    }
}
#endif
