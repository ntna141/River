import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct BookFile {
    private struct Part {
        let id: String
        let place: String
        let type: String
        let properties: Set<Substring>
    }

    private let file: ZippedFile
    private var parts: [Part] = []
    private var order: [String] = []
    private var cover: String?

    init?(_ book: URL) {
        guard let file = ZippedFile(book) else { return nil }
        self.file = file
        var found: String?
        file.read("META-INF/container.xml") { event in
            if case .start("rootfile", let attributes) = event { found = attributes["full-path"] }
            return found == nil
        }
        guard let package = found else { return nil }
        file.read(package) { event in
            guard case .start(let name, let attributes) = event else { return true }
            switch name {
            case "meta":
                if attributes["name"] == "cover" { cover = attributes["content"] }
            case "item":
                guard let place = attributes["href"] else { break }
                parts.append(Part(
                    id: attributes["id"] ?? "", place: ZippedFile.path(to: place, from: package), type: attributes["media-type"] ?? "",
                    properties: Set(attributes["properties"]?.split(separator: " ") ?? [])
                ))
            case "itemref":
                if let id = attributes["idref"] { order.append(id) }
            default: break
            }
            return true
        }
    }

    static func canRead(_ type: UTType) -> Bool {
        type.conforms(to: .epub)
    }

    func cover(side: CGFloat) -> CGImage? {
        let pictures = parts.filter { $0.type.hasPrefix("image/") }
        let found = pictures.first { $0.properties.contains("cover-image") } ?? pictures.first { $0.id == cover }
            ?? pictures.first { "\($0.id) \($0.place)".lowercased().contains("cover") }
        guard let found, let data = file.contents(of: found.place), let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ] as CFDictionary)
    }

    func pages(upTo limit: Int) -> [String] {
        let locked = locked()
        let named = Dictionary(parts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let chapters = order.compactMap { named[$0] }.filter {
            !$0.type.hasPrefix("image/") && !$0.properties.contains("nav") && !locked.contains($0.place)
        }
        var pages: [String] = []
        var left = limit
        for chapter in chapters where left > 0 {
            let text = file.contents(of: chapter.place).map(BookProse.text) ?? ""
            pages.append(String(text.prefix(left)))
            left -= pages[pages.count - 1].count
        }
        return pages
    }

    private func locked() -> Set<String> {
        var locked: Set<String> = []
        file.read("META-INF/encryption.xml") { event in
            if case .start("CipherReference", let attributes) = event, let place = attributes["URI"] {
                locked.insert(ZippedFile.path(to: place, from: ""))
            }
            return true
        }
        return locked
    }
}
