#if os(macOS)
import Foundation
import RiverKit
import UniformTypeIdentifiers

struct RichNote {
    let text: String
    let attachments: [Attachment]

    init(markdown: String, images: [ChromePage.Image], in folder: URL) throws {
        var text = markdown
        var attachments: [Attachment] = []
        for image in images {
            guard let type = UTType(mimeType: image.type), let ending = type.preferredFilenameExtension else { continue }
            let name = "image-\(attachments.count + 1).\(ending)"
            let file = folder.appendingPathComponent(name)
            try image.data.write(to: file)
            attachments.append(Attachment(name: name, type: type.identifier, contents: file))
            text = text.replacingOccurrences(of: "](\(image.url)", with: "](\(name)")
        }
        self.text = text
        self.attachments = attachments
    }
}
#endif
