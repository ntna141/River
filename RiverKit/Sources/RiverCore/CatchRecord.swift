import Foundation
import RiverKit
import UniformTypeIdentifiers

public struct CatchRecord: Equatable, Sendable {
    public let source: Item.Source?
    public let fileName: String

    public init(source: Item.Source?, type: UTType = .heic) {
        let ending = type.preferredFilenameExtension ?? "heic"
        if case .app(let name, _, _, _)? = source {
            let app = name.trimmingCharacters(in: .whitespacesAndNewlines)
            fileName = "\(app.isEmpty ? "Window" : app).\(ending)"
        } else {
            fileName = "Screenshot.\(ending)"
        }
        self.source = source
    }

    public var header: String {
        note("")
    }

    public func attachment(_ encoded: EncodedCatch, crop: Crop? = nil) -> Attachment {
        Attachment(name: fileName, type: encoded.type.identifier, contents: encoded.file, crop: crop)
    }

    public func title(of article: String? = nil) -> String {
        let heading = Titled(article ?? "").title.trimmingCharacters(in: .whitespaces)
        if !heading.isEmpty {
            return heading
        }
        if case .app(_, _, let window?, _)? = source {
            return window
        }
        return ""
    }

    public func note(_ article: String) -> String {
        let picture = NotePicture.line(of: fileName)
        let words = String(Titled(article).body.drop(while: \.isNewline))
        return Titled(title: title(of: article), body: [picture, words].filter { !$0.isEmpty }.joined(separator: "\n\n")).text
    }
}
