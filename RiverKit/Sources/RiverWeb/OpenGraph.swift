import Foundation
import libxml2

extension DownloadedPage {
    func openGraph() throws -> ExtractedPage? {
        guard response.mime == "text/html" || response.mime == "application/xhtml+xml" else { return nil }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 512 * 1024) else { return nil }
        return Self.openGraph(data, source: response.request, base: response.url)
    }

    static func metaTags(_ data: Data) -> [String: [String]]? {
        let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
        let document = data.withUnsafeBytes {
            htmlReadMemory($0.baseAddress?.assumingMemoryBound(to: CChar.self), Int32($0.count), nil, "UTF-8", Int32(options))
        }
        guard let document else { return nil }
        defer { xmlFreeDoc(document) }
        guard let root = xmlDocGetRootElement(document), let head = xmlFirstElementChild(root),
              String(cString: head.pointee.name) == "head" else { return nil }
        var tags = [String: [String]]()
        var node = xmlFirstElementChild(head)
        while let element = node {
            node = xmlNextElementSibling(element)
            guard String(cString: element.pointee.name) == "meta" else { continue }
            var attributes = [String: String]()
            var attribute = element.pointee.properties
            while let current = attribute {
                attribute = current.pointee.next
                if let value = current.pointee.children?.pointee.content {
                    attributes[String(cString: current.pointee.name)] = String(cString: value).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            guard let key = attributes["property"] ?? attributes["name"],
                  let value = attributes["content"], !value.isEmpty else { continue }
            tags[key.lowercased(), default: []].append(value)
        }
        return tags
    }

    static func openGraph(_ data: Data, source: URL, base: URL) -> ExtractedPage? {
        guard let tags = metaTags(data) else { return nil }
        let keys = ["og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src"]
        let images = keys.flatMap { tags[$0] ?? [] }
            .compactMap { URL(string: $0, relativeTo: base)?.absoluteURL }
            .filter(\.isWebURL)
        guard !images.isEmpty else { return nil }
        return ExtractedPage(
            url: source, title: tags["og:title"]?.first ?? tags["twitter:title"]?.first ?? "",
            previewURLs: images, summary: tags["og:description"]?.first ?? tags["twitter:description"]?.first
        )
    }
}
