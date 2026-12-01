#if os(macOS)
import Foundation
import RiverKit
import UniformTypeIdentifiers

public struct CatchRecord: Equatable, Sendable {
    public let source: Item.Source
    public let tags: Set<String>
    public let fileName: String

    public init(target: CatchTarget, url: URL?, window: String? = nil, type: UTType = .heic) {
        let app = target.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let window = window ?? target.title
        let ending = type.preferredFilenameExtension ?? "heic"
        fileName = "\(app.isEmpty ? "Window" : app).\(ending)"
        source = .app(name: target.appName, bundleID: target.bundleID, window: window.isEmpty ? nil : window, url: url)
        tags = Self.tag(appName: target.appName, url: url).map { [$0] } ?? []
    }

    public var header: String {
        note("")
    }

    public func attachment(_ encoded: EncodedCatch) -> Attachment {
        Attachment(name: fileName, type: encoded.type.identifier, contents: encoded.file)
    }

    public func title(of article: String? = nil) -> String {
        let heading = Titled(article ?? "").title.trimmingCharacters(in: .whitespaces)
        if !heading.isEmpty {
            return heading
        }
        if case .app(_, _, let window?, _) = source {
            return window
        }
        return ""
    }

    public func note(_ article: String) -> String {
        let picture = NotePicture.line(of: fileName)
        let words = String(Titled(article).body.drop(while: \.isNewline))
        return Titled(title: title(of: article), body: [picture, words].filter { !$0.isEmpty }.joined(separator: "\n\n")).text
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
