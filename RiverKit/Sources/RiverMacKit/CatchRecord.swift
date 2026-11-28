#if os(macOS)
import Foundation
import RiverKit
import UniformTypeIdentifiers

public struct CatchRecord: Equatable, Sendable {
    public let text: String
    public let source: Item.Source
    public let tags: Set<String>
    public let fileName: String

    public init(target: CatchTarget, page: CaughtText) {
        text = page.text
        let app = target.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        fileName = "\(app.isEmpty ? "Window" : app).png"
        source = .app(
            name: target.appName, bundleID: target.bundleID, window: target.title.isEmpty ? nil : target.title, url: page.url
        )
        tags = Self.tag(appName: target.appName, url: page.url).map { [$0] } ?? []
    }

    public func attachment(_ encoded: EncodedCatch, text: String = "") -> Attachment {
        Attachment(name: fileName, type: UTType.png.identifier, contents: encoded.file, text: text)
    }

    static func tag(appName: String, url: URL?) -> String? {
        if let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
           var host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty {
            if host.hasPrefix("www.") {
                host.removeFirst(4)
            }
            return host
        }
        let name = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}
#endif
