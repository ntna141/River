import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import RiverLibrary

@Suite struct BookCoverTests {
    private func picture(width: Int, height: Int) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func book(_ details: String, in directory: URL) throws -> URL {
        let data = try zipped([
            ("META-INF/container.xml", Data("<container><rootfiles><rootfile full-path=\"OEBPS/book.opf\"/></rootfiles></container>".utf8)),
            ("OEBPS/book.opf", Data("<package xmlns:opf=\"opf\">\(details)</package>".utf8)),
            ("OEBPS/map.jpg", try picture(width: 90, height: 30)),
            ("OEBPS/art/front 1.jpg", try picture(width: 60, height: 90)),
        ])
        let file = directory.appendingPathComponent("\(UUID().uuidString).epub")
        try data.write(to: file)
        return file
    }

    private static let map = "<item id=\"map\" href=\"map.jpg\" media-type=\"image/jpeg\"/>"

    @Test(arguments: [
        "<manifest>\(map)<item id=\"p1\" href=\"art/front%201.jpg\" media-type=\"image/jpeg\" properties=\"cover-image\"/></manifest>",
        "<metadata><meta name=\"cover\" content=\"p1\"/></metadata><manifest>\(map)<item id=\"p1\" href=\"art/front%201.jpg\" media-type=\"image/jpeg\"/></manifest>",
        "<manifest><item id=\"cover\" href=\"cover.xhtml\" media-type=\"application/xhtml+xml\"/>\(map)<item id=\"Cover-1\" href=\"art/front%201.jpg\" media-type=\"image/jpeg\"/></manifest>",
    ]) func aBookShowsItsCover(_ details: String) async throws {
        try await withLibrary { library, directory in
            try await FileImport.store(try book(details, in: directory), in: library)
            let item = try #require(try await library.items().first)
            let cover = try #require(try await library.files(of: item.id).first { $0.name == "cover.jpg" })
            let image = try #require(await library.picture(cover.id, crop: nil))
            #expect(image.width == 60)
            #expect(image.height == 90)
        }
    }

    @Test func aBookWithoutACoverOrADamagedOneHasNone() throws {
        let directory = FileManager.default.temporaryDirectory
        let plain = try book("<manifest>\(Self.map)</manifest>", in: directory)
        let missing = try book("<manifest><item id=\"cover\" href=\"gone.jpg\" media-type=\"image/jpeg\"/></manifest>", in: directory)
        defer { for file in [plain, missing] { try? FileManager.default.removeItem(at: file) } }
        #expect(BookFile(plain)?.cover(side: 100) == nil)
        #expect(BookFile(missing)?.cover(side: 100) == nil)
        try Data("not a book".utf8).write(to: plain)
        #expect(BookFile(plain)?.cover(side: 100) == nil)
    }
}
