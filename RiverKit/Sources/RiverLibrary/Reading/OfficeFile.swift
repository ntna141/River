import Foundation
import UniformTypeIdentifiers
import ZIPFoundation

struct OfficeFile {
    struct Link {
        let id: String
        let kind: String
        let part: String
    }

    private static let largestPart = 64_000_000

    private let archive: Archive
    private let entries: [String: Entry]

    init?(_ file: URL) {
        guard let archive = try? Archive(url: file, accessMode: .read, pathEncoding: nil) else { return nil }
        self.archive = archive
        entries = Dictionary(archive.map { ($0.path.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
    }

    static func canRead(_ type: UTType) -> Bool {
        UTType("org.openxmlformats.openxml").map(type.conforms(to:)) == true
    }

    func pages(upTo limit: Int) -> [String] {
        var pages: [String] = []
        var left = limit
        for read in readers() where left > 0 {
            let text = read(left).prefix(left)
            left -= text.count
            pages.append(String(text))
        }
        return pages
    }

    func read(_ part: String, skipping skipped: Set<String> = [], handle: (XMLEvent) -> Bool) {
        guard let entry = entries[part.lowercased()] else { return }
        var data = Data()
        _ = try? archive.extract(entry, skipCRC32: true) { piece in
            data += piece
            if data.count >= Self.largestPart { throw CancellationError() }
        }
        XMLEvents.read(data, skipping: skipped, handle: handle)
    }

    private func readers() -> [(Int) -> String] {
        guard let main = links(from: "").first(where: { $0.kind == "officeDocument" })?.part else { return [] }
        let links = links(from: main)
        var root = ""
        var listed: [[String: String]] = []
        read(main, skipping: ["extLst"]) { event in
            guard case .start(let name, let attributes) = event else { return true }
            if root.isEmpty { root = name }
            if name == "sldId" || name == "sheet" { listed.append(attributes) }
            return root != "document"
        }
        let parts = listed.map { attributes in
            links.first { link in attributes.contains { $0.key.hasSuffix(":id") && $0.value == link.id } }?.part
        }
        switch root {
        case "document":
            return [prose([main] + links.filter { $0.kind == "footnotes" || $0.kind == "endnotes" }.map(\.part))]
        case "presentation":
            return parts.map { slide in
                slide.map { prose([$0] + self.links(from: $0).filter { $0.kind == "notesSlide" }.map(\.part)) } ?? { _ in "" }
            }
        case "workbook":
            let book = OfficeSheets(in: self, workbook: main, links: links)
            return zip(parts, listed).map { sheet, details in
                guard let sheet, details["state"] ?? "visible" == "visible" else { return { _ in "" } }
                return { limit in
                    let text = book.text(of: sheet, upTo: limit)
                    guard !text.isEmpty, parts.count > 1, let name = details["name"] else { return text }
                    return "\(name)\n\(text)"
                }
            }
        default:
            return []
        }
    }

    private func prose(_ parts: [String]) -> (Int) -> String {
        { limit in
            parts.map { OfficeProse.text(of: $0, in: self, upTo: limit) }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    private func links(from part: String) -> [Link] {
        var folder = part.split(separator: "/").map(String.init)
        let name = folder.popLast() ?? ""
        var links: [Link] = []
        read((folder + ["_rels", "\(name).rels"]).joined(separator: "/")) { event in
            guard case .start("Relationship", let attributes) = event, attributes["TargetMode"] != "External",
                  let id = attributes["Id"], let kind = attributes["Type"]?.split(separator: "/").last, let target = attributes["Target"]
            else { return true }
            var path = target.hasPrefix("/") ? [] : folder
            for step in (target.removingPercentEncoding ?? target).split(separator: "/") where step != "." {
                if step == ".." { _ = path.popLast() } else { path.append(String(step)) }
            }
            links.append(Link(id: id, kind: String(kind), part: path.joined(separator: "/")))
            return true
        }
        return links
    }
}
