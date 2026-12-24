import Foundation
import RiverLibrary
import RiverUI
import Testing

@Suite struct EditorPictureTests {
    private let id = FileID()
    private let item = Item.ID(rawValue: "item")

    private func picture(crop: Crop? = nil, preview: Data? = nil, contents: FileInfo.Contents) -> EditorPicture {
        EditorPicture(
            file: FileInfo(id: id, item: item, name: "a.png", type: "public.png", preview: preview, crop: crop, contents: contents),
            size: nil
        )
    }

    @Test func aFileThatArrivesChangesTheImageButNotItsID() {
        let waiting = picture(contents: .previewOnly).image
        let arrived = picture(contents: .local(URL(fileURLWithPath: "/tmp/a.png"), size: 3)).image
        #expect(waiting != arrived)
        #expect(waiting.id == arrived.id)
        #expect(waiting == picture(contents: .previewOnly).image)
        #expect(waiting != picture(preview: Data([1]), contents: .previewOnly).image)
    }

    @Test func aCropChangesTheID() {
        let crop = Crop(x: 0, y: 0, width: 0.5, height: 0.5)
        #expect(picture(contents: .previewOnly).image.id != picture(crop: crop, contents: .previewOnly).image.id)
    }

    @Test func wholeLocalFilesAreReadAsTheyAreAndOthersAreMade() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("river-tests-\(UUID().uuidString).png")
        try Data("whole".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let made: EditorThumbnailLoader = { _, maxSide in (Data("made \(maxSide)".utf8), "image/heic") }

        let whole = EditorPicture.loader(for: ["a.png": picture(contents: .local(url, size: 5))], library: nil, loadThumbnail: made)
        let first = await whole("a.png", 1600)
        #expect(first?.data == Data("whole".utf8) && first?.type == "image/png")
        #expect(await whole("b.png", 1600) == nil)

        let crop = Crop(x: 0, y: 0, width: 0.5, height: 0.5)
        let cropped = EditorPicture.loader(
            for: ["a.png": picture(crop: crop, contents: .local(url, size: 5))], library: nil, loadThumbnail: made
        )
        let second = await cropped("a.png", 1600)
        #expect(second?.data == Data("made 1600".utf8) && second?.type == "image/heic")

        let preview = EditorPicture.loader(
            for: ["a.png": picture(preview: Data("small".utf8), contents: .previewOnly)], library: nil, loadThumbnail: nil
        )
        let third = await preview("a.png", 1600)
        #expect(third?.data == Data("small".utf8) && third?.type == "image/jpeg")
    }
}
