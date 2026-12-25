import Foundation
import Testing
import WebKit
@testable import RiverWeb

@MainActor
struct ExtractorTests {
    private struct Found: Decodable {
        struct Post: Decodable {
            let url: String
            let title: String
            let frame: [Double]
        }

        let url: String
        let markdown: String
        let posts: [Post]
    }

    private func extract(_ body: String, at address: String) async throws -> Found {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let html = "<!doctype html><html><head><title>Page</title><style>body { margin: 0 }</style></head><body>\(body)</body></html>"
        view.loadHTMLString(html, baseURL: try #require(URL(string: address)))
        repeat { try await Task.sleep(for: .milliseconds(50)) } while view.isLoading
        let script = try String(contentsOf: #require(PageLoader.extractorURL), encoding: .utf8)
        let value = try await view.evaluateJavaScript(script + "\nJSON.stringify(RiverExtractor.extract())", contentWorld: .defaultClient)
        return try JSONDecoder().decode(Found.self, from: Data(#require(value as? String).utf8))
    }

    private func tweet(_ name: String, _ text: String, top: Int, height: Int) -> String {
        """
        <article data-testid="tweet" style="position: absolute; top: \(top)px; left: 200px; width: 600px; height: \(height)px">
        <div data-testid="User-Name"><a href="/\(name)">\(name)</a> <a href="/\(name)">@\(name)</a>
        <a href="/\(name)/status/1"><time datetime="2026-12-22T10:00:00.000Z">Dec 22</time></a></div>
        <div data-testid="tweetText"><span>\(text)</span></div></article>
        """
    }

    @Test(arguments: [
        #"<a href="https://x.com/FoxNews/status/2006823362182394125">a clip</a>"#,
        #"<a href="https://x.com/FoxNews/status/2006823362182394125"><time datetime="2026-01-08">Jan 8</time></a>"#,
    ])
    func anArticleLinkingToAPostElsewhereIsNotThatPost(_ link: String) async throws {
        let paragraph = "<p>Measuring how people live together is hard, and the first attempt dates back to 1980.</p>"
        let likers = #"<div><img src="https://images.invalid/post-media/liker.png" alt="Johan Modig's avatar" width="32" height="32"></div>"#
        let comments = String(repeating: #"<div role="article"><p>I liked this one.</p></div>"#, count: 3)
        let page = try await extract(
            "<article><h1>Individualist societies are less lonely</h1>\(String(repeating: paragraph, count: 40))<p>See \(link).</p>\(likers)</article>\(comments)",
            at: "https://statsandsociety.substack.com/p/individualist"
        )
        #expect(page.posts.isEmpty)
        #expect(page.url == "https://statsandsociety.substack.com/p/individualist")
        #expect(page.markdown.contains("Measuring how people live together"))
        #expect(page.markdown.hasPrefix("# Individualist societies are less lonely"))
    }

    @Test(arguments: ["sticky", "fixed"])
    func aPostBehindTheHeaderIsNotOnScreen(_ position: String) async throws {
        let header = """
        <div style="position: \(position); top: 0; left: 0; margin-left: 200px; width: 600px; height: 54px; z-index: 2">For you</div>
        """
        let page = try await extract(
            header + tweet("hidden", "This one has been scrolled away.", top: -62, height: 138)
                + tweet("shown", "Introducing a font.", top: 76, height: 700) + tweet("next", "Further down.", top: 776, height: 300),
            at: "https://x.com/home"
        )
        #expect(page.posts.map(\.url) == ["https://x.com/shown/status/1"])
        #expect(!page.markdown.contains("scrolled away"))
    }

    @Test func everyPostInViewIsKept() async throws {
        let page = try await extract(
            tweet("one", "The first post.", top: 0, height: 380) + tweet("two", "The second post.", top: 380, height: 400)
                + #"<div style="position: fixed; top: 0; left: 450px; width: 100px; height: 60px">New posts</div>"#,
            at: "https://x.com/home"
        )
        #expect(page.posts.map(\.url) == ["https://x.com/one/status/1", "https://x.com/two/status/1"])
        #expect(page.posts.first?.frame.dropFirst().first == 0)
    }
}
