import Foundation
import libxml2

enum SocialPost: Equatable {
    case instagram(String)
    case instagramShare(URL)
    case x(String, String)

    init?(_ url: URL) {
        guard url.isWebURL, let host = url.host()?.lowercased() else { return nil }
        let path = url.path()
        switch host {
        case "instagram.com", "www.instagram.com", "m.instagram.com":
            if path.hasPrefix("/share/") {
                self = .instagramShare(url)
                return
            }
            guard let match = path.wholeMatch(of: #//(?:[A-Za-z0-9_.]+/)?(?:p|reels?|tv)/([A-Za-z0-9_-]+)(?:/embed)?/?/#) else { return nil }
            self = .instagram(String(match.1))
        case "x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com":
            guard let match = path.wholeMatch(of: #//([A-Za-z0-9_]{1,15}|i/web)/status/([0-9]+)(?:/(?:photo|video)/[0-9]+)?/?/#) else { return nil }
            self = .x(String(match.1), String(match.2))
        default:
            return nil
        }
    }

    static func instagramPost(at url: URL, html: Data) -> SocialPost? {
        if case .instagram(let code) = SocialPost(url) { return .instagram(code) }
        guard let address = DownloadedPage.metaTags(html.prefix(512 * 1024))?["og:url"]?.first,
              let canonical = URL(string: address), case .instagram(let code) = SocialPost(canonical) else { return nil }
        return .instagram(code)
    }

    var embedURL: URL {
        switch self {
        case .instagramShare(let url):
            return url
        case .instagram(let code):
            return URL(string: "https://www.instagram.com/p/\(code)/embed/")!
        case .x(let handle, let id):
            return URL(string: "https://publish.twitter.com/oembed")!.appending(queryItems: [
                URLQueryItem(name: "url", value: "https://twitter.com/\(handle)/status/\(id)"),
                URLQueryItem(name: "omit_script", value: "true"),
                URLQueryItem(name: "hide_thread", value: "true"),
            ])
        }
    }

    func extract(_ data: Data, source: URL) -> ExtractedPage? {
        switch self {
        case .instagramShare:
            return nil
        case .instagram(let code):
            return instagramPage(data, code: code, source: source)
        case .x(_, let id):
            guard let embed = try? JSONDecoder().decode(Tweet.self, from: data),
                  case .x(_, id) = SocialPost(embed.url),
                  let body = embed.text else { return nil }
            return ExtractedPage(url: source, title: "\(embed.author_name) on X", markdown: body, author: embed.author_name, site: "X")
        }
    }

    private func instagramPage(_ data: Data, code: String, source: URL) -> ExtractedPage? {
        let html = String(decoding: data, as: UTF8.self)
        for match in html.matches(of: #/"contextJSON"\s*:\s*("(?:[^"\\]++|\\.)*")/#) {
            guard let json = try? JSONDecoder().decode(String.self, from: Data(match.1.utf8)),
                  let context = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                  let graph = context["gql_data"] as? [String: Any],
                  let post = graph["shortcode_media"] as? [String: Any],
                  post["shortcode"] as? String == code else { continue }
            let children = nodes(post["edge_sidecar_to_children"])
            var seen = Set<URL>()
            let images = (children.isEmpty ? [post] : children).compactMap { node -> URL? in
                guard let address = node["display_url"] as? String, let url = URL(string: address),
                      url.isWebURL, url.scheme == "https", seen.insert(url).inserted else { return nil }
                return url
            }
            guard !images.isEmpty else { continue }
            let owner = (post["owner"] as? [String: Any])?["username"] as? String
            let caption = nodes(post["edge_media_to_caption"]).first?["text"] as? String ?? ""
            let title = owner.map { "@\($0) on Instagram" } ?? "Instagram"
            let pictures = images.map { "![](\($0.absoluteString))" }
            let body = ([caption] + pictures).filter { !$0.isEmpty }.joined(separator: "\n\n")
            return ExtractedPage(url: source, title: title, markdown: body, images: images, author: owner, site: "Instagram")
        }
        return nil
    }

    private func nodes(_ value: Any?) -> [[String: Any]] {
        let edges = (value as? [String: Any])?["edges"] as? [[String: Any]] ?? []
        return edges.compactMap { $0["node"] as? [String: Any] }
    }
}

private struct Tweet: Decodable {
    let url: URL
    let author_name: String
    let html: String

    var text: String? {
        let data = Data(html.utf8)
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
        let document = data.withUnsafeBytes {
            htmlReadMemory($0.baseAddress?.assumingMemoryBound(to: CChar.self), Int32($0.count), nil, "UTF-8", Int32(options))
        }
        guard let document else { return nil }
        defer { xmlFreeDoc(document) }
        guard let context = xmlXPathNewContext(document) else { return nil }
        defer { xmlXPathFreeContext(context) }
        guard let result = xmlXPathEvalExpression("(//blockquote)[1]/p", context) else { return nil }
        defer { xmlXPathFreeObject(result) }
        guard let nodes = result.pointee.nodesetval?.pointee else { return nil }
        var paragraphs = [String]()
        for index in 0..<Int(nodes.nodeNr) {
            paragraphs.append(text(in: nodes.nodeTab[index]))
        }
        let text = paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private func text(in parent: xmlNodePtr?) -> String {
        var result = ""
        var child = parent?.pointee.children
        while let node = child {
            child = node.pointee.next
            if node.pointee.type == XML_TEXT_NODE, let content = node.pointee.content {
                result += String(cString: content)
            } else if node.pointee.type == XML_ELEMENT_NODE {
                switch String(cString: node.pointee.name) {
                case "br": result += "\n"
                case "a":
                    let label = text(in: node)
                    if let href = xmlHasProp(node, "href")?.pointee.children?.pointee.content,
                       let url = URL(string: String(cString: href)), url.isWebURL {
                        result += "[\(label)](\(url.absoluteString))"
                    } else {
                        result += label
                    }
                case "script", "style": break
                default: result += text(in: node)
                }
            }
        }
        return result
    }
}
