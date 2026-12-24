import Foundation
import Testing
@testable import RiverLibrary

@Suite struct CatchStorageTests {
    @Test func anItemIsFoundByItsWindowTitleAndApp() async throws {
        try await withLibrary { library, _ in
            let source = Item.Source.app(name: "Safari", bundleID: "com.apple.Safari", window: "TAP Air Portugal", url: nil)
            let caught = try await library.add("Continue to payment", source: source)
            _ = try await library.add("portugal trip packing list")

            #expect(try await library.search("TAP Air").map(\.id) == [caught])
            #expect(try await library.search("safari").map(\.id) == [caught])
            #expect(try await library.search("payment").map(\.id) == [caught])
        }
    }

    @Test func changingTheSourceUpdatesWhatSearchFinds() async throws {
        try await withLibrary { library, directory in
            let caught = try await library.add(
                "", source: .app(name: "Slack", bundleID: nil, window: "standup notes", url: nil)
            )
            let reopened = try Library(directory: directory)
            #expect(try await reopened.search("standup").map(\.id) == [caught])
            try await reopened.delete(caught)
            #expect(try await reopened.search("standup").isEmpty)
        }
    }

    @Test func anItemAndItsFileAreSavedTogether() async throws {
        try await withLibrary { library, directory in
            let picture = try source(in: directory, "pixels")
            let (item, file) = try await library.add(
                "page text", tags: ["x.com"], attaching: Attachment(name: "Chrome.png", type: "public.png", contents: picture)
            )
            #expect(try await library.item(item).text == "page text")
            #expect(try await library.files(of: item).map(\.id) == [file])
        }
    }

    @Test func aFailedAttachmentLeavesNoItemBehind() async throws {
        try await withLibrary { library, directory in
            let missing = directory.appendingPathComponent("never-written.png")
            await #expect(throws: (any Error).self) {
                try await library.add("page text", attaching: Attachment(name: "a.png", type: "public.png", contents: missing))
            }
            let remaining = try await library.items()
            #expect(remaining.isEmpty)
        }
    }
}
