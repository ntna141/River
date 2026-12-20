import Foundation
import RiverKit
import Testing
import UniformTypeIdentifiers
@testable import RiverWebKit

struct SocialPostTests {
    @Test func selectsOnlySupportedPermalinks() throws {
        let instagram = URL(string: "https://www.instagram.com/river/p/Ab_C-1/?img_index=3")!
        let page = ExtractedPage(url: instagram, markdown: "Related posts", images: [instagram])
        let link = try #require(SharedLink(instagram, page: page))
        #expect(link.page == nil)
        #expect(SocialPost(instagram)?.embedURL.absoluteString == "https://www.instagram.com/p/Ab_C-1/embed/")
        let twitter = URL(string: "https://mobile.twitter.com/river/status/123/photo/1?s=20")!
        let embed = try #require(SocialPost(twitter)?.embedURL)
        #expect(embed.host() == "publish.twitter.com")
        #expect(URLComponents(url: embed, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "https://twitter.com/river/status/123")
        #expect(SocialPost(URL(string: "https://x.com/i/web/status/123")!) == .x("i/web", "123"))
        #expect(SocialPost(URL(string: "https://x.com/home")!) == nil)
        #expect(SocialPost(URL(string: "https://instagram.com/river/")!) == nil)
        #expect(SocialPost(URL(string: "https://instagram.com.example.org/p/Ab_C-1/")!) == nil)
    }

    @Test(arguments: ["https://www.instagram.com/share/AbCd123", "https://instagram.com/share/p/Ab-C/?igsh=abc"])
    func ignoresRelatedPostsFromTheInstagramShareSheet(_ address: String) async throws {
        let url = try #require(URL(string: address))
        let related = URL(string: "https://example.org/related")!
        let page = ExtractedPage(url: url, markdown: "Related posts", images: [related], previewURLs: [related])
        let json = String(decoding: try JSONEncoder().encode(page), as: UTF8.self)
        let value = [NSExtensionJavaScriptPreprocessingResultsKey: ["url": address, "page": json]]
        let item = NSExtensionItem()
        item.attachments = [NSItemProvider(item: value as NSDictionary, typeIdentifier: UTType.propertyList.identifier)]
        let link = try #require(await SharedLink.read([item]))
        #expect(link.url == url)
        #expect(link.page == nil)
        #expect(SocialPost(url) == .instagramShare(url))
    }

    @Test func resolvesInstagramSharesWithoutFollowingRelatedPostLinks() throws {
        let share = URL(string: "https://www.instagram.com/share/AbCd123")!
        let destination = URL(string: "https://www.instagram.com/p/A_---bc/?evlk=abc")!
        let html = Data("""
        <html><head><meta property="og:url" content="https://www.instagram.com/river/p/AbCd/"></head>
        <body><a href="/p/other/">Related posts</a></body></html>
        """.utf8)
        #expect(SocialPost.instagramPost(at: destination, html: html) == .instagram("A_---bc"))
        #expect(SocialPost.instagramPost(at: share, html: html) == .instagram("AbCd"))
        #expect(SocialPost.instagramPost(at: share, html: Data("<a href='/p/other/'>Related posts</a>".utf8)) == nil)
    }

    @Test func keepsOnlyTheRequestedCarouselInOrder() throws {
        let url = URL(string: "https://instagram.com/p/AbCd/?img_index=2")!
        let post = try #require(SocialPost(url))
        let json = #"""
        {"gql_data":{"shortcode_media":{
            "shortcode":"AbCd","owner":{"username":"river"},
            "display_url":"https://example.org/cover",
            "edge_media_to_caption":{"edges":[{"node":{"text":"One \"day\"\n🏞"}}]},
            "edge_sidecar_to_children":{"edges":[
                {"node":{"display_url":"https://example.org/second?a=1&b=2"}},
                {"node":{"display_url":"file:///private/photo"}},
                {"node":{"display_url":"https://example.org/first","is_video":true}},
                {"node":{"display_url":"https://example.org/first"}}
            ]},
            "related":[{"display_url":"https://example.org/related"}]
        }}}
        """#
        let context = String(decoding: try JSONEncoder().encode(json), as: UTF8.self)
        let other = context.replacingOccurrences(of: "AbCd", with: "Other")
        let html = """
        <img src="https://example.org/profile"><script>
        init([{"contextJSON":\(other)},{"contextJSON":\(context)}])
        </script>
        """
        let page = try #require(post.extract(Data(html.utf8), source: url))
        #expect(page.url == url)
        #expect(page.author == "river")
        #expect(page.previewURLs.isEmpty)
        #expect(page.images.map(\.absoluteString) == ["https://example.org/second?a=1&b=2", "https://example.org/first"])
        #expect(page.markdown == "One \"day\"\n🏞\n\n![](https://example.org/second?a=1&b=2)\n\n![](https://example.org/first)")
        #expect(post.extract(Data(html.replacingOccurrences(of: "AbCd", with: "Other").utf8), source: url) == nil)
        #expect(post.extract(Data(#"{"contextJSON":null}"#.utf8), source: url) == nil)
    }

    @Test(arguments: ["photo", "invalid", "unavailable"])
    func keepsTweetTextAndLinksWithOrWithoutAPreview(_ preview: String) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let url = URL(string: "https://x.com/river/status/123?s=20")!
        let post = try #require(SocialPost(url))
        let json = try JSONEncoder().encode([
            "url": "https://twitter.com/river/status/123",
            "author_name": "River",
            "html": """
            <blockquote class="twitter-tweet"><p>Water &amp; sky<br>See <a href="https://t.co/abc">map</a></p>
            &mdash; River <a href="https://x.com/river/status/123">Today</a></blockquote><script>ignored()</script>
            """,
        ])
        #expect(SocialPost.x("river", "124").extract(json, source: url) == nil)
        var job = LinkDownload(url: url, page: nil, notes: "Keep")
        job.state = .downloading
        try await library.enqueueDownload(job)
        let source = root.appending(path: "temporary")
        try json.write(to: source)
        let response = try #require(HTTPURLResponse(
            url: post.embedURL, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]
        ))
        try DownloadedPage.store(source, request: post.embedURL, response: response, in: library.downloadsDirectory.appending(path: job.ticket.uuidString))
        let server = try CaptureServer()
        let base = try await server.start()
        defer { server.stop() }
        let queue = DownloadQueue(library: library, fetchPreview: { address in
            #expect(address == url)
            if preview == "unavailable" { throw URLError(.timedOut) }
            let (image, _) = try await URLSession.shared.data(from: base.appending(path: preview))
            return LinkPreview(title: "Different title", image: image)
        })
        await queue.resume()
        let item = try #require(try await library.items().first)
        #expect(item.source == .link(url))
        #expect(item.text == "# River on X\n\nKeep")
        let file = try #require(try await library.files(of: item.id).first)
        #expect(file.name == (preview == "photo" ? "preview.png" : "page.md"))
        if preview == "photo" {
            #expect(try await library.thumbnail(of: file.id, maxSide: 100) != nil)
        }
        #expect(try await library.text(of: file.id) == [0: "# River on X\n\nWater & sky\nSee [map](https://t.co/abc)"])
    }
}

extension SocialPostTests {
    @Test func fallsBackToOnlyTheFirstPostPreview() async throws {
        let server = try CaptureServer()
        let base = try await server.start()
        defer { server.stop() }
        let url = URL(string: "https://www.instagram.com/p/AbCd/")!
        let post = try #require(SocialPost(url))
        let html = """
        <html><head><meta property="og:title" content="Post">
        <meta property="og:image" content="\(base.appending(path: "photo"))">
        <meta property="og:image" content="\(base.appending(path: "other"))">
        </head><body><img src="\(base.appending(path: "other"))"></body></html>
        """
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let downloaded = try response(html, url: url, directory: root)
        let document = try await WebCapture().capture(post, source: url, downloaded: downloaded, previewOnly: true)
        defer { document.removeTemporaryFiles() }
        #expect(document.url == url)
        #expect(document.attachments.map(\.name) == ["preview.png"])
    }

    @Test func aMissingCarouselImageLeavesTheDownloadRetryable() async throws {
        let url = URL(string: "https://www.instagram.com/p/AbCd/")!
        let post = try #require(SocialPost(url))
        let json = #"""
        {"gql_data":{"shortcode_media":{"shortcode":"AbCd",
        "edge_sidecar_to_children":{"edges":[{"node":{"display_url":"https://127.0.0.1:0/missing"}}]}}}}
        """#
        let context = String(decoding: try JSONEncoder().encode(json), as: UTF8.self)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let downloaded = try response("{\"contextJSON\":\(context)}", url: post.embedURL, directory: root)
        await #expect(throws: URLError.self) {
            try await WebCapture().capture(post, source: url, downloaded: downloaded)
        }
    }

    private func response(_ html: String, url: URL, directory: URL) throws -> DownloadedPage {
        let file = directory.appendingPathExtension("html")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(html.utf8).write(to: file)
        let http = try #require(HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"]
        ))
        try DownloadedPage.store(file, request: url, response: http, in: directory)
        return try DownloadedPage(in: directory)
    }
}
