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
        let record = CatchRecord(
            target: target(app: "Google Chrome", bundleID: "com.google.Chrome", title: "Home / X"),
            page: CaughtText(text: "the timeline", url: url, method: .walk)
        )
        #expect(record.text == "the timeline")
        #expect(record.tags == ["x.com"])
        #expect(record.source == .app(name: "Google Chrome", bundleID: "com.google.Chrome", window: "Home / X", url: url))
    }

    @Test func otherAppsAreTaggedWithTheirName() {
        let record = CatchRecord(target: target(app: "Slack", title: ""), page: CaughtText(text: "", url: nil, method: .none))
        #expect(record.tags == ["Slack"])
        #expect(record.source == .app(name: "Slack", bundleID: nil, window: nil, url: nil))
    }

    @Test func nonWebAddressesFallBackToTheAppName() throws {
        let url = try #require(URL(string: "file:///Users/me/notes.html"))
        let record = CatchRecord(target: target(app: "Safari"), page: CaughtText(text: "", url: url, method: .walk))
        #expect(record.tags == ["Safari"])
    }

    @Test func aBlankAppNameGivesNoTag() {
        let record = CatchRecord(target: target(app: "  "), page: CaughtText(text: "", url: nil, method: .none))
        #expect(record.tags.isEmpty)
    }

    @Test func theScreenshotIsNamedAfterTheApp() {
        let encoded = EncodedCatch(file: URL(fileURLWithPath: "/tmp/x.png"))
        let named = CatchRecord(target: target(app: "Slack"), page: CaughtText(text: "", url: nil, method: .none))
        #expect(named.attachment(encoded) == Attachment(name: "Slack.png", type: "public.png", contents: encoded.file))
        let unnamed = CatchRecord(target: target(app: " "), page: CaughtText(text: "", url: nil, method: .none))
        #expect(unnamed.attachment(encoded).name == "Window.png")
    }

    @Test func aNoteShowsTheScreenshotUnderItsTitle() {
        let record = CatchRecord(target: target(app: "Google Chrome"), page: CaughtText(text: "", url: nil, method: .chrome))
        #expect(record.note("# Attention\n\nThe dominant models") == "# Attention\n\n![](Google%20Chrome.png)\n\nThe dominant models")
        #expect(record.note("# Attention") == "# Attention\n\n![](Google%20Chrome.png)")
        #expect(record.note("The dominant models\n\n# Later") == "![](Google%20Chrome.png)\n\nThe dominant models\n\n# Later")
        #expect(record.note("## Smaller\n\nwords") == "![](Google%20Chrome.png)\n\n## Smaller\n\nwords")
    }

    @Test func theTitleIsThePageHeadingOrElseTheWindowTitle() {
        let record = CatchRecord(
            target: target(app: "Google Chrome", title: "Attention | arXiv"), page: CaughtText(text: "", url: nil, method: .chrome)
        )
        #expect(record.title(of: "# Attention Is All You Need\n\nThe dominant models") == "Attention Is All You Need")
        #expect(record.title(of: "The dominant models") == "Attention | arXiv")
        #expect(record.title() == "Attention | arXiv")
        #expect(record.note("The dominant models") == "# Attention | arXiv\n\n![](Google%20Chrome.png)\n\nThe dominant models")
        let unnamed = CatchRecord(target: target(app: "Slack"), page: CaughtText(text: "", url: nil, method: .none))
        #expect(unnamed.title() == "")
    }
}
#endif
