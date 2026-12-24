import Foundation
import RiverUI
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct UnusedImagesTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func day(_ number: Double) -> Date {
        start.addingTimeInterval(number * 24 * 60 * 60)
    }

    private func image(_ name: String, in directory: URL) throws -> RiverLibrary.Attachment {
        RiverLibrary.Attachment(name: name, type: "public.png", contents: try source(in: directory, name))
    }

    private func names(_ library: Library, _ item: Item.ID) async throws -> [String] {
        try await library.files(of: item).map(\.name)
    }

    @Test func anImageIsRemovedThirtyDaysAfterItsLineIs() async throws {
        try await withLibrary { library, directory in
            let added = try await library.add("Trip\n\n![](image-1.png)\n![](image-2.png)", kind: .note, attaching: [
                try image("image-1.png", in: directory), try image("image-2.png", in: directory),
            ])
            #expect(try await library.sweepUnusedImages(at: day(0), deleting: true).isEmpty)
            #expect(try await library.sweepUnusedImages(at: day(90), deleting: true).isEmpty)

            try await library.setText("Trip\n\n![](image-2.png)", of: added.item)
            #expect(try await library.sweepUnusedImages(at: day(100), deleting: true).isEmpty)
            #expect(try await library.sweepUnusedImages(at: day(129.9), deleting: true).isEmpty)
            #expect(try await library.sweepUnusedImages(at: day(130), deleting: false).isEmpty)
            #expect(try storedFiles(directory).count == 2)
            #expect(try await library.sweepUnusedImages(at: day(130), deleting: true) == [added.files[0]])
            #expect(try await names(library, added.item) == ["image-2.png"])
            #expect(try storedFiles(directory) == [added.files[1].rawValue])
            #expect(try rows(directory, in: "unused_images") == 0)
            #expect(try await library.item(added.item).text == "Trip\n\n![](image-2.png)")
        }
    }

    @Test func aLineThatComesBackStartsTheWaitAgain() async throws {
        try await withLibrary { library, directory in
            let added = try await library.add("Trip", kind: .note, attaching: [try image("image-1.png", in: directory)])
            try await library.sweepUnusedImages(at: day(0), deleting: true)
            #expect(try rows(directory, in: "unused_images") == 1)

            try await library.setText("Trip\n\n![](image-1.png)", of: added.item)
            #expect(try await library.sweepUnusedImages(at: day(40), deleting: true).isEmpty)
            #expect(try rows(directory, in: "unused_images") == 0)

            try await library.setText("Trip", of: added.item)
            #expect(try await library.sweepUnusedImages(at: day(41), deleting: true).isEmpty)
            #expect(try await library.sweepUnusedImages(at: day(70), deleting: true).isEmpty)
            #expect(try await library.sweepUnusedImages(at: day(71), deleting: true) == added.files)
        }
    }

    @Test func imagesWrittenInACapturedPageAreUsed() async throws {
        try await withLibrary { library, directory in
            let caught = try await library.add(
                .unembedded("Words\n\n![](image-1.png)"), kind: .picture, title: "Page",
                attaching: try image("Safari.png", in: directory),
                additionalAttachments: [try image("image-1.png", in: directory), try image("image-2.png", in: directory)]
            )
            try await library.sweepUnusedImages(at: day(0), deleting: true)
            try await library.sweepUnusedImages(at: day(31), deleting: true)
            #expect(try await names(library, caught.item) == ["Safari.png", "image-1.png"])
        }
    }

    @Test(arguments: [Item.Kind.link, .picture, .note, .doc, nil])
    func onlyImagesFromInsideANoteAreEverRemoved(_ kind: Item.Kind?) async throws {
        try await withLibrary { library, directory in
            let kept = ["Safari.png", "preview.jpg", "document.pdf", "image-old.png", "my image-1.png", "image-3 copy.png"]
            let item = try await library.add("Words", kind: kind)
            for name in kept + ["image-1.png"] {
                try await library.addFile(to: item, name: name, type: "public.png", contents: try source(in: directory, name))
            }
            try await library.sweepUnusedImages(at: day(0), deleting: true)
            #expect(try await library.sweepUnusedImages(at: day(31), deleting: true).count == 1)
            #expect(try await names(library, item) == kept)
        }
    }

    @Test(arguments: [(Item.Kind.link, true), (.picture, true), (nil, true), (.note, false), (.doc, false)])
    func aCaptureKeepsTheOnlyPictureItHas(_ kind: Item.Kind?, _ isKept: Bool) async throws {
        try await withLibrary { library, directory in
            let item = try await library.add("Words", kind: kind)
            try await library.addFile(to: item, name: "image-1.png", type: "public.png", contents: try source(in: directory, "x"))
            try await library.sweepUnusedImages(at: day(0), deleting: true)
            try await library.sweepUnusedImages(at: day(31), deleting: true)
            #expect(try await names(library, item) == (isKept ? ["image-1.png"] : []))
        }
    }

    @Test func pageTextWhoseFileHasNotArrivedStillCounts() async throws {
        try await withLibrary { library, directory in
            let added = try await library.add("Page", kind: .note, attaching: [try image("image-1.png", in: directory)])
            try await library.change(added.item) { try $0.setFileText("![](image-1.png)", of: FileID(), page: 0) }
            try await library.sweepUnusedImages(at: day(0), deleting: true)
            #expect(try await library.sweepUnusedImages(at: day(31), deleting: true).isEmpty)
            #expect(try await names(library, added.item) == ["image-1.png"])
        }
    }

    @Test func aNoteBeingEditedIsLeftAlone() async throws {
        try await withLibrary { library, directory in
            let added = try await library.add("Trip", kind: .note, attaching: [try image("image-1.png", in: directory)])
            try await library.sweepUnusedImages(at: day(0), deleting: true)
            await library.beginEditing(added.item)
            #expect(try await library.sweepUnusedImages(at: day(31), deleting: true).isEmpty)
            await library.endEditing(added.item)
            #expect(try await library.sweepUnusedImages(at: day(31), deleting: true) == added.files)
        }
    }

    @Test func marksAreNotAnnouncedButRemovalsAre() async throws {
        try await withLibrary { library, directory in
            _ = try await library.add("Trip", kind: .note, attaching: [try image("image-1.png", in: directory)])
            try await expect(library, signals: false) { try await library.sweepUnusedImages(at: day(0), deleting: true) }
            try await expect(library, signals: true) { try await library.sweepUnusedImages(at: day(31), deleting: true) }
        }
    }

    @Test func aNotesCardSkipsImagesNoLongerInIt() async throws {
        try await withLibrary { library, directory in
            let added = try await library.add("Trip\n\n![](image-1.png)\n![](image-2.png)", kind: .note, attaching: [
                try image("image-1.png", in: directory), try image("image-2.png", in: directory),
            ])
            var shown: [Item.ID: LibraryEntry.Picture] = [:]
            for (text, expected) in [
                ("Trip\n\n![](image-1.png)\n![](image-2.png)", added.files[0]), ("Trip\n\n![](image-2.png)", added.files[1]),
                ("Trip", nil), ("Trip\n\n![](image-1.png)", added.files[0]),
            ] {
                try await library.setText(text, of: added.item)
                shown.apply(await shown.refreshed(for: [try await library.item(added.item)], in: library))
                #expect(shown[added.item]?.file == expected)
            }
        }
    }
}
